"""Pinned Praxis overlay v1 contract, independent of Helm's JSON serializer."""
import hashlib
import json
import pathlib
import re
import subprocess
import textwrap
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def render(values=None, fixture=None):
    command = ["helm", "template", "routing-test", str(ROOT / "charts/enmaas"),
               "--namespace", "routing-test", "--show-only", "templates/praxis-routing-configmaps.yaml"]
    if fixture:
        command += ["-f", str(ROOT / fixture)]
    command += ["-f", "-"]
    result = subprocess.run(command, input=json.dumps(values or {}, ensure_ascii=False), text=True,
                            capture_output=True)
    if result.returncode:
        raise AssertionError(result.stderr)
    return [json.loads(textwrap.dedent(body)) for body in re.findall(
        r"(?m)^  routing-overlay.json: \|\n((?:    [^\n]*\n|\n)*)", result.stdout)]


def catalog_bundle(values=None, fixture=None):
    command = ["helm", "template", "routing-test", str(ROOT / "charts/enmaas"), "--namespace", "routing-test"]
    if fixture:
        command += ["-f", str(ROOT / fixture)]
    for template in ["model-catalog-configmap", "metering-deployment", "rbac"]:
        command += ["--show-only", "templates/" + template + ".yaml"]
    result = subprocess.run(command + ["-f", "-"], input=json.dumps(values or {}), text=True, capture_output=True, check=True)
    return result.stdout


def custom(model, target):
    return {"providers": {"openai": {"enabled": False}, "custom": [{
        "name": "qwen-gpu", "host": "10.0.0.4", "port": 8000,
        "tls": {"enabled": False}, "auth": {"type": "bearer", "existingSecret": "qwen-upstream", "secretKey": "VLLM_API_KEY"},
        "models": [{"name": model, "targetModel": target}]}]},
        "praxis": {"allowPrivateUpstreams": True}}


class RoutingOverlayContract(unittest.TestCase):
    def check_envelope(self, doc):
        self.assertEqual(doc["schema_version"], "1.0.0")
        overlay = doc["overlay"]
        semantic = {key: overlay[key] for key in ("candidates", "local_site", "network", "selection_policy") if key in overlay}
        canonical = json.dumps(semantic, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
        digest = hashlib.sha256(canonical).hexdigest()
        self.assertEqual(doc["revision"], {"kind": "content_addressed", "algorithm": "sha256", "value": digest})
        self.assertEqual(doc["content_digest"], {"algorithm": "sha256", "value": digest})
        self.assertEqual(doc["scope"]["namespace"], "routing-test")
        self.assertEqual(doc["scope"]["network"], overlay["network"])
        self.assertEqual(doc["scope"]["local_site"], overlay["local_site"])
        self.assertEqual(doc["provenance"]["source_name"], overlay["network"])
        self.assertTrue(doc["provenance"]["source_uid"])
        self.assertGreater(doc["provenance"]["source_generation"], 0)
        self.assertNotIn("generated_at", overlay)
        for candidate in overlay["candidates"]:
            if "target_model" in candidate:
                self.assertTrue(candidate.get("provider") or candidate.get("paths"), "target_model needs explicit legacy provider routing in an envelope")

    def test_all_examples(self):
        for fixture in [None, "examples/values-openai.yaml", "examples/values-anthropic.yaml",
                        "examples/values-multi-provider.yaml", "examples/values-external-postgres.yaml", "examples/values-qos.yaml"]:
            with self.subTest(fixture=fixture):
                docs = render(fixture=fixture)
                self.assertTrue(docs)
                for doc in docs:
                    self.check_envelope(doc)

    def test_pricetag_flat_catalog_projection_and_wiring(self):
        for fixture in [None, "examples/values-openai.yaml", "examples/values-anthropic.yaml",
                        "examples/values-multi-provider.yaml", "examples/values-external-postgres.yaml", "examples/values-qos.yaml"]:
            with self.subTest(fixture=fixture):
                bundle = catalog_bundle(fixture=fixture)
                bodies = re.findall(r"(?m)^  routing-overlay.json: \|\n((?:    [^\n]*\n|\n)*)", bundle)
                self.assertEqual(len(bodies), 1, "PriceTag needs a flat projection in the existing catalog ConfigMap")
                projection = json.loads(textwrap.dedent(bodies[0]))
                native = [candidate for doc in render(fixture=fixture) for candidate in doc["overlay"]["candidates"]]
                self.assertEqual({(c["name"], c["cluster"], c["owned_by"]) for c in projection["candidates"]},
                                 {(c["name"], c["cluster"], c["owned_by"]) for c in native})
                for candidate in projection["candidates"]:
                    self.assertEqual(set(candidate), {"name", "cluster", "owned_by"})
                self.assertRegex(bundle, r'name: ROUTING_OVERLAY_CONFIGMAPS\n\s+value: "routing-test-enmaas-model-catalog"')
                self.assertRegex(bundle, r'name: PIPELINE_CONFIGMAP\n\s+value: "routing-test-enmaas-praxis-config"')
                self.assertRegex(bundle, r'resourceNames:\n(?:\s+- [^\n]+\n)*\s+- "routing-test-enmaas-model-catalog"')
                self.assertIn("  praxis.yaml: |", bundle)

    def test_alias_catalog_and_checksum_change(self):
        values = custom("local/qwen", "qwen-served")
        before = catalog_bundle(values)
        self.assertIn('"name":"local/qwen"', before)
        self.assertNotIn('"name":"qwen-served"', before)
        values["providers"]["custom"][0]["models"].append({"name": "local/second", "targetModel": "qwen-served"})
        after = catalog_bundle(values)
        self.assertNotEqual(re.search(r"checksum/model-catalog: (\w+)", before)[1], re.search(r"checksum/model-catalog: (\w+)", after)[1])

    def test_nonalias_routes_preserve_existing_provider_metadata(self):
        for candidate in render()[0]["overlay"]["candidates"]:
            self.assertNotIn("provider", candidate)

    def test_alias_and_canonical_string_escaping(self):
        for target in ["qwen3.8-27b-int4", "a<&>b", "unicode-é-😀", "a\u2028\u2028\u2029b", r"literal\u2028\u2029", "slash\\\u2028\\\u2029"]:
            with self.subTest(target=target):
                values = custom("bootstrap/qwen", target)
                doc = render(values)[0]
                self.check_envelope(doc)
                self.assertEqual(doc["overlay"]["candidates"][0]["target_model"], target)
                self.assertEqual(doc, render(values)[0], "unchanged values must render deterministically")


if __name__ == "__main__":
    unittest.main()
