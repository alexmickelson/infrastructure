import json
import os
import pathlib
import re
import shlex
import subprocess
import tempfile
import time
import unittest

import yaml


ROOT = pathlib.Path(__file__).resolve().parents[3]
MANIFEST = ROOT / "kubernetes/victoriametrics/image-ages.yml"
DASHBOARD = ROOT / "kubernetes/grafana/image-ages-dashboard.yml"


def documents():
    return [item for item in yaml.safe_load_all(MANIFEST.read_text()) if item]


def script():
    return documents()[1]["data"]["ages.sh"]


def dashboard():
    return json.loads(yaml.safe_load(DASHBOARD.read_text())["data"]["image-ages.json"])


def panel(identifier):
    return next(item for item in dashboard()["panels"] if item["id"] == identifier)


def expressions():
    return " ".join(target["expr"] for item in dashboard()["panels"] for target in item.get("targets", []))


def collector(env, curl):
    """Run the collector with a stubbed curl, returning the finished process."""
    prelude = "curl() {\n%s\n}\nexport -f curl\n" % curl
    environment = {"PATH": os.environ["PATH"], "PROM_URL": "http://prometheus.test", "LEDGER": env["LEDGER"], "PUSH": "0"}
    environment.update(env)
    return subprocess.run(["bash", "-c", prelude + script()], capture_output=True, text=True, env=environment, timeout=60)


IMAGE_QUERY = '{"status":"success","data":{"result":[{"metric":{"image":"docker.io/example/app:1.0","image_id":"docker.io/example/app@sha256:%s"}}]}}' % ("a" * 64)
MANIFEST_JSON = '{"config":{"digest":"sha256:cfg"}}'
BLOB_JSON = '{"created":"2026-01-02T03:04:05Z"}'

STUB_TEMPLATE = """
  case "$*" in
    */api/v1/query*) printf '%s' @QUERY@ ;;
    *auth.docker.io*|*/token*) printf '%s' '{"token":"test"}' ;;
    */manifests/*) printf '%s' @MANIFEST@ ;;
    */blobs/*) printf '%s' @BLOB@ ;;
    *) printf '%s' '{}' ;;
  esac
"""

STUB_OK = STUB_TEMPLATE.replace("@QUERY@", shlex.quote(IMAGE_QUERY)).replace("@MANIFEST@", shlex.quote(MANIFEST_JSON)).replace("@BLOB@", shlex.quote(BLOB_JSON))
STUB_NO_REGISTRY = STUB_TEMPLATE.replace("@QUERY@", shlex.quote(IMAGE_QUERY)).replace("@MANIFEST@", "'{\"errors\":[{\"code\":\"UNAUTHORIZED\"}]}'").replace("@BLOB@", "''")

HEADER = "image,digest,tag,created,first_seen,last_seen\n"
CACHED_ROW = "docker.io/example/app,sha256:%s,1.0,2026-01-02T03:04:05Z,2026-12-01T00:00:00Z,2026-12-01T00:00:00Z\n" % ("a" * 64)


class CollectorTests(unittest.TestCase):
    def setUp(self):
        self.ledger = pathlib.Path(os.environ.get("IMAGE_AGES_TEST_LEDGER", "/tmp")) / ("images-%s.csv" % id(self))
        self.addCleanup(self.ledger.unlink, missing_ok=True)

    def test_first_run_dates_the_image_and_writes_the_ledger(self):
        result = collector({"LEDGER": str(self.ledger)}, STUB_OK)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn('image_lookup_success{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 1' % ("a" * 64), result.stdout)
        self.assertIn('image_created_timestamp_seconds{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 1767323045' % ("a" * 64), result.stdout)
        self.assertIn("image_report_last_success_timestamp_seconds ", result.stdout)
        rows = self.ledger.read_text().splitlines()
        self.assertEqual("image,digest,tag,created,first_seen,last_seen", rows[0])
        self.assertEqual("docker.io/example/app,sha256:%s,1.0,2026-01-02T03:04:05Z" % ("a" * 64), ",".join(rows[1].split(",")[:4]))

    def test_recorded_digest_is_not_looked_up_again(self):
        self.ledger.write_text(HEADER + CACHED_ROW)
        result = collector({"LEDGER": str(self.ledger)}, STUB_NO_REGISTRY)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn('image_lookup_success{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 1' % ("a" * 64), result.stdout)
        self.assertIn("} 1767323045", result.stdout)
        self.assertNotIn("registry-unauthorized", result.stderr)
        self.assertEqual(2, len(self.ledger.read_text().splitlines()))
        self.assertEqual(CACHED_ROW.split(",")[4], self.ledger.read_text().splitlines()[1].split(",")[4])

    def test_registry_failure_is_reported_with_its_reason_and_not_cached(self):
        result = collector({"LEDGER": str(self.ledger)}, STUB_NO_REGISTRY)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn('image_lookup_success{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 0' % ("a" * 64), result.stdout)
        self.assertIn('image_created_timestamp_seconds{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 0' % ("a" * 64), result.stdout)
        self.assertIn('image_lookup_failure{image="docker.io/example/app",tag="1.0",digest="sha256:%s",reason="registry-unauthorized"} 1' % ("a" * 64), result.stdout)
        self.assertIn("docker.io/example/app: registry-unauthorized", result.stderr)
        self.assertEqual(HEADER, self.ledger.read_text())

    def test_ledger_keeps_images_that_stopped_running(self):
        self.ledger.write_text(HEADER + CACHED_ROW + "docker.io/example/gone,sha256:%s,2.0,2025-05-05T00:00:00Z,2026-12-01T00:00:00Z,2026-12-01T00:00:00Z\n" % ("b" * 64))
        result = collector({"LEDGER": str(self.ledger)}, STUB_OK)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertNotIn("image_lookup_success{image=\"docker.io/example/gone", result.stdout)
        self.assertIn("docker.io/example/gone", self.ledger.read_text())

    def test_empty_image_list_fails_without_a_success_heartbeat(self):
        empty = '{"status":"success","data":{"result":[]}}'
        stub = STUB_TEMPLATE.replace("@QUERY@", shlex.quote(empty)).replace("@MANIFEST@", "''").replace("@BLOB@", "''")
        result = collector({"LEDGER": str(self.ledger)}, stub)
        self.assertNotEqual(0, result.returncode)
        self.assertNotIn("image_report_last_success_timestamp_seconds", result.stdout)

    def test_missing_ledger_directory_fails_loudly(self):
        result = collector({"LEDGER": "/nonexistent-dir/images.csv"}, STUB_OK)
        self.assertNotEqual(0, result.returncode)
        self.assertNotIn("image_report_last_success_timestamp_seconds", result.stdout)

    def test_collector_carries_no_version_comparison(self):
        for token in ["version_checker", "latest_version", "image_outdated_days", "image_update_waiting_days", "plausible"]:
            self.assertNotIn(token, script())


class DashboardTests(unittest.TestCase):
    def test_chart_manager_matches_every_chart_application(self):
        config = json.loads((ROOT / "renovate.json").read_text())
        patterns = [re.compile(pattern[1:-1]) for pattern in config["argocd"]["managerFilePatterns"]]
        charts = []
        for path in (ROOT / "kubernetes/argocd").rglob("*.yml"):
            for item in yaml.safe_load_all(path.read_text()):
                if not isinstance(item, dict) or item.get("kind") != "Application":
                    continue
                sources = item["spec"].get("sources", [item["spec"].get("source", {})])
                if any(source.get("chart") for source in sources):
                    charts.append(path.relative_to(ROOT).as_posix())
        self.assertGreater(len(charts), 10)
        self.assertEqual([], [path for path in charts if not any(pattern.search(path) for pattern in patterns)])

    def test_dashboard_reports_image_age_in_days(self):
        card = panel(1)
        self.assertEqual("d", card["fieldConfig"]["defaults"]["unit"])
        self.assertEqual({"index": 0, "text": "n/a", "color": "orange"}, card["fieldConfig"]["defaults"]["mappings"][0]["options"]["-1"])
        steps = card["fieldConfig"]["defaults"]["thresholds"]["steps"]
        self.assertEqual({"color": "#7f1d1d", "value": 30, "gt": True}, steps[-1])
        self.assertEqual("image", card["repeat"])
        self.assertIn("image_created_timestamp_seconds", card["targets"][0]["expr"])

    def test_dashboard_keeps_every_image_on_the_board(self):
        expression = panel(1)["targets"][0]["expr"]
        self.assertIn("* last_over_time(image_lookup_success", expression)
        self.assertIn("(1 - last_over_time(image_lookup_success", expression)
        self.assertIn("-1", expression)

    def test_dashboard_names_the_images_it_cannot_date(self):
        self.assertIn("image_lookup_failure", panel(5)["targets"][0]["expr"])
        self.assertIn("image_lookup_success", panel(3)["targets"][0]["expr"])
        self.assertEqual("none", panel(3)["fieldConfig"]["defaults"]["unit"])
        self.assertIn("image_report_last_success_timestamp_seconds", panel(2)["targets"][0]["expr"])
        self.assertEqual("s", panel(2)["fieldConfig"]["defaults"]["unit"])

    def test_dashboard_reads_only_the_age_pipeline(self):
        for token in ["version_checker", "latest_version", "image_outdated_days", "image_update_waiting_days"]:
            self.assertNotIn(token, expressions())
        self.assertIn("image_created_timestamp_seconds", dashboard()["templating"]["list"][0]["query"]["query"])

    def test_every_panel_declares_the_victoriametrics_datasource(self):
        for item in dashboard()["panels"]:
            self.assertEqual("victoriametrics", item["datasource"]["uid"], item["title"])
            for target in item.get("targets", []):
                self.assertEqual("victoriametrics", target["datasource"]["uid"], item["title"])


class PipelineTests(unittest.TestCase):
    def cronjob(self):
        return documents()[2]["spec"]["jobTemplate"]["spec"]["template"]["spec"]["containers"][0]

    def test_cronjob_mounts_the_ledger_volume(self):
        container = self.cronjob()
        mounts = {mount["name"]: mount["mountPath"] for mount in container["volumeMounts"]}
        self.assertEqual("/data", mounts["ledger"])
        self.assertEqual("/scripts", mounts["script"])
        claim = next(volume for volume in documents()[2]["spec"]["jobTemplate"]["spec"]["template"]["spec"]["volumes"] if volume["name"] == "ledger")
        self.assertEqual("image-ages", claim["persistentVolumeClaim"]["claimName"])
        self.assertEqual("/data/images.csv", dict((item["name"], item["value"]) for item in container["env"])["LEDGER"])
        self.assertEqual("1", dict((item["name"], item["value"]) for item in container["env"])["PUSH"])

    def test_claim_is_a_local_path_pvc(self):
        claim = documents()[0]
        self.assertEqual("PersistentVolumeClaim", claim["kind"])
        self.assertEqual("local-path", claim["spec"]["storageClassName"])
        self.assertEqual(["ReadWriteOnce"], claim["spec"]["accessModes"])

    def test_registry_dates_use_coreutils_in_cronjob(self):
        command = self.cronjob()["args"][0]
        self.assertIn("coreutils", command)
        for stamp in ["2026-11-24T19:50:11.49616Z", "Fri, 26 Jun 2026 09:57:35 -0000"]:
            result = subprocess.run(["date", "-u", "-d", stamp, "+%s"], capture_output=True, text=True)
            self.assertEqual(0, result.returncode, result.stderr)

    def alpine(self, command, scripts, extra_bindings=(), timeout=180):
        rootfs = os.environ.get("IMAGE_REPORT_TEST_ALPINE_ROOT", "")
        if not rootfs:
            self.skipTest("Alpine rootfs integration endpoint not configured")
        invocation = ["nix", "shell", "nixpkgs#proot", "-c", "proot", "-0", "-r", rootfs,
                      "-b", "/etc/resolv.conf:/etc/resolv.conf", "-b", scripts + ":/scripts", "-w", "/",
                      *[argument for binding in extra_bindings for argument in ("-b", binding)],
                      "/bin/sh", "-c",
                      "export PATH=/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin; " + command]
        return subprocess.run(invocation, capture_output=True, text=True, timeout=timeout)

    def test_cronjob_startup_runs_in_alpine(self):
        with tempfile.TemporaryDirectory() as directory:
            pathlib.Path(directory, "ages.sh").write_text('set -e\ndate --version >/dev/null\ndate -u -d "2026-11-24T19:50:11.49616Z" +%s\ndate -u -d "Fri, 26 Jun 2026 09:57:35 -0000" +%s\n')
            result = self.alpine(self.cronjob()["args"][0], directory)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(["1795549811", "1782467855"], result.stdout.splitlines())

    def test_collector_runs_in_alpine_userspace(self):
        with tempfile.TemporaryDirectory() as scripts, tempfile.TemporaryDirectory() as data, tempfile.TemporaryDirectory() as binaries:
            pathlib.Path(scripts, "ages.sh").write_text(script())
            pathlib.Path(data, "seed").write_text("")
            pathlib.Path(binaries, "curl").write_text("#!/bin/sh\n" + STUB_OK.replace("@QUERY@", shlex.quote(IMAGE_QUERY)).replace("@MANIFEST@", shlex.quote(MANIFEST_JSON)).replace("@BLOB@", shlex.quote(BLOB_JSON)))
            pathlib.Path(binaries, "curl").chmod(0o755)
            command = self.cronjob()["args"][0]
            result = self.alpine("PUSH=0 LEDGER=/data/images.csv PROM_URL=http://prometheus.test " + command, scripts,
                                 ["%s:/usr/local/bin" % binaries, "%s:/data" % data])
            ledger = pathlib.Path(data, "images.csv")
            self.assertTrue(ledger.exists(), result.stderr)
            self.assertIn('image_lookup_success{image="docker.io/example/app",tag="1.0",digest="sha256:%s"} 1' % ("a" * 64), result.stdout)
            self.assertIn("image,digest,tag,created,first_seen,last_seen", ledger.read_text())


class QueryTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        url = os.environ.get("IMAGE_AGES_TEST_VM", "")
        if not re.match(r"^http://127\.0\.0\.1:[0-9]+$", url):
            raise unittest.SkipTest("local VictoriaMetrics integration endpoint not configured")
        cls.url = url
        cls.now = int(time.time())
        cls.import_fixtures()

    @classmethod
    def import_fixtures(cls):
        day = 86400
        rows = [
            (cls.now - 40 * day, cls.now - 3600, "ages.test/one/app", "1.0", "a" * 64, 1, ""),
            (0, cls.now - 3600, "ages.test/two/app", "1.0", "b" * 64, 0, "registry-unauthorized"),
            (cls.now - 5 * day, cls.now - 7200, "ages.test/three/app", "1.0", "c" * 64, 1, ""),
            (0, cls.now - 60, "ages.test/three/app", "1.0", "c" * 64, 0, "no-build-timestamp"),
            (0, cls.now - 7200, "ages.test/four/app", "1.0", "d" * 64, 0, "registry-unauthorized"),
            (cls.now - 2 * day, cls.now - 60, "ages.test/four/app", "1.0", "d" * 64, 1, ""),
            (cls.now - 100 * day, cls.now - 8 * 3600, "ages.test/five/app", "1.0", "e" * 64, 1, ""),
        ]
        lines = []
        for created, stamp, image, tag, digest, success, reason in rows:
            labels = 'image="%s",tag="%s",digest="sha256:%s"' % (image, tag, digest)
            lines.append("image_created_timestamp_seconds{%s} %s %s" % (labels, created, stamp * 1000))
            lines.append("image_lookup_success{%s} %s %s" % (labels, success, stamp * 1000))
            if reason:
                lines.append('image_lookup_failure{%s,reason="%s"} 1 %s' % (labels, reason, stamp * 1000))
        lines.append("image_report_last_success_timestamp_seconds %s %s" % (cls.now - 60, (cls.now - 60) * 1000))
        upload = subprocess.run(["curl", "-fsS", "-X", "POST", "--data-binary", "@-", cls.url + "/api/v1/import/prometheus"], input="\n".join(lines) + "\n", text=True, capture_output=True)
        if upload.returncode != 0:
            raise AssertionError(upload.stderr)
        subprocess.run(["curl", "-fsS", cls.url + "/internal/force_flush"], check=True, capture_output=True)

    def evaluate(self, identifier, image="ages.test/.*"):
        expression = panel(identifier)["targets"][0]["expr"].replace("$image", image)
        result = subprocess.run(["curl", "-fsS", "-G", self.url + "/api/v1/query", "--data-urlencode", "query=" + expression, "--data-urlencode", "time=%s" % self.now], capture_output=True, text=True, check=True)
        return json.loads(result.stdout)["data"]["result"]

    def by_image(self, identifier, image="ages.test/.*"):
        return {row["metric"]["image"]: float(row["value"][1]) for row in self.evaluate(identifier, image)}

    def scalar(self, identifier):
        rows = self.evaluate(identifier)
        self.assertEqual(1, len(rows))
        return float(rows[0]["value"][1])

    def test_dated_image_reports_its_age(self):
        self.assertEqual(40, round(self.by_image(1, "ages.test/one/app")["ages.test/one/app"]))

    def test_undateable_image_reports_the_sentinel(self):
        self.assertEqual(-1, self.by_image(1, "ages.test/two/app")["ages.test/two/app"])

    def test_newer_failure_supersedes_an_older_dated_collection(self):
        self.assertEqual(-1, self.by_image(1, "ages.test/three/app")["ages.test/three/app"])

    def test_newer_collection_supersedes_an_older_failure(self):
        self.assertEqual(2, round(self.by_image(1, "ages.test/four/app")["ages.test/four/app"]))

    def test_image_absent_from_the_window_leaves_no_card(self):
        self.assertEqual({}, self.by_image(1, "ages.test/five/app"))

    def test_undateable_count_and_table_agree_with_the_cards(self):
        self.assertEqual(2, round(self.scalar(3)))
        self.assertEqual({"ages.test/two/app", "ages.test/three/app"}, set(self.by_image(5)))
        reasons = {row["metric"]["image"]: row["metric"]["reason"] for row in self.evaluate(5)}
        self.assertEqual({"ages.test/two/app": "registry-unauthorized", "ages.test/three/app": "no-build-timestamp"}, reasons)

    def test_heartbeat_reports_seconds_since_the_last_run(self):
        self.assertEqual(60, round(self.scalar(2)))

    def test_variable_lists_the_images_that_are_running(self):
        result = subprocess.run(["curl", "-fsS", "-G", self.url + "/api/v1/label/image/values", "--data-urlencode", 'match[]=image_created_timestamp_seconds{image=~"ages.test/.*"}', "--data-urlencode", "start=%s" % (self.now - 6 * 3600), "--data-urlencode", "end=%s" % self.now], capture_output=True, text=True, check=True)
        self.assertEqual(["ages.test/five/app", "ages.test/four/app", "ages.test/one/app", "ages.test/three/app", "ages.test/two/app"], sorted(json.loads(result.stdout)["data"]))


if __name__ == "__main__":
    unittest.main()
