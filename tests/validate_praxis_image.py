"""Opt-in validation with the exact chart image; no cluster or real credentials.

Example: python3 tests/validate_praxis_image.py --connection amd-remote
"""
import argparse
import json
import re
import shlex
import subprocess
import textwrap

from test_routing_overlays import ROOT, custom, render


def blocks(rendered):
    for document in re.split(r"(?m)^---\n", rendered):
        for key, raw in re.findall(r"(?m)^  (praxis.yaml|routing-overlay.json): \|\n((?:    [^\n]*\n|\n)*)", document):
            path = "praxis.yaml" if key == "praxis.yaml" else "routing/" + (
                "unified" if "routing-unified\n" in document else "openai") + "/routing-overlay.json"
            yield path, textwrap.dedent(raw)


def validate(engine, connection, image, files, expected=None):
    directory = "/tmp/enmaas-validation"
    script = "set -eu; mkdir -p " + directory + "/routing/openai " + directory + "/routing/unified " + directory + "/secrets; "
    for name, body in files.items():
        body = body.replace("/etc/praxis/routing/", directory + "/routing/").replace("/etc/praxis-secrets/", directory + "/secrets/")
        script += "printf %s " + shlex.quote(body) + " > " + shlex.quote(directory + "/" + name) + "; "
    script += "exec /usr/local/bin/praxis-ai --validate -c " + directory + "/praxis.yaml"
    command = [engine] + (["--connection", connection] if connection else [])
    command += ["run", "--rm", "--network", "none", "-e", "CUSTOM_PROVIDER_QWEN_GPU_API_KEY=synthetic-validation-key",
                "--entrypoint", "/bin/sh", image, "-c", script]
    result = subprocess.run(command, capture_output=True, text=True, timeout=90)
    if expected:
        if result.returncode == 0 or expected not in result.stderr:
            raise AssertionError("pinned image did not reject the negative control as expected")
    elif result.returncode:
        # All configuration/credentials used here are synthetic, never live values.
        raise AssertionError("pinned image validation failed: " + result.stderr[-2000:])

def isolated_overlay(document):
    overlay_path = "routing/openai/routing-overlay.json"
    return {"praxis.yaml": json.dumps({
                "listeners": [{"name": "validation", "address": "127.0.0.1:8080", "filter_chains": ["validation"]}],
                "filter_chains": [{"name": "validation", "filters": [{"filter": "model_catalog", "format": "openai", "overlay_file": "/tmp/enmaas-validation/routing/openai/routing-overlay.json"}, {"filter": "intelligent_route", "overlay_file": "/tmp/enmaas-validation/routing/openai/routing-overlay.json"}]}]}),
                overlay_path: json.dumps(document, ensure_ascii=False)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", default="podman", choices=["podman", "docker"])
    parser.add_argument("--connection", help="optional Podman connection; never used for Kubernetes")
    args = parser.parse_args()
    if args.connection and args.engine != "podman":
        parser.error("--connection requires podman")
    deployment = subprocess.check_output(["helm", "template", "routing-test", str(ROOT / "charts/enmaas"),
                                          "--show-only", "templates/praxis-deployment.yaml"], text=True)
    image = re.search(r'^\s+image: "([^"]+)"', deployment, re.M)[1]
    values = custom("bootstrap/qwen", "qwen3.8-27b-int4")
    rendered = subprocess.run(["helm", "template", "routing-test", str(ROOT / "charts/enmaas"), "--namespace", "routing-test",
                               "-f", "-", "--show-only", "templates/praxis-configmap.yaml", "--show-only", "templates/praxis-routing-configmaps.yaml"],
                              input=json.dumps(values), capture_output=True, text=True, check=True).stdout
    files = dict(blocks(rendered))
    files["secrets/metering-token"] = "synthetic-validation-token"
    validate(args.engine, args.connection, image, files)
    print("PASS: full rendered GPU-alias gateway configuration")
    overlay_path = "routing/openai/routing-overlay.json"
    envelope = json.loads(files[overlay_path])
    legacy = dict(files)
    legacy[overlay_path] = json.dumps(envelope["overlay"])
    validate(args.engine, args.connection, image, legacy, "provider profiles require a versioned content-addressed overlay")
    print("PASS: original flat-alias failure reproduced")
    tampered = dict(files)
    envelope["overlay"]["candidates"][0]["target_model"] = "tampered-model"
    tampered[overlay_path] = json.dumps(envelope)
    validate(args.engine, args.connection, image, tampered, "digest mismatch")
    print("PASS: tampered semantic content rejected")
    for owner in ["a<&>b", "unicode-é-😀", "a\u2028\u2028\u2029b", r"literal\u2028\u2029", "slash\\\u2028\\\u2029"]:
        escaped = custom("bootstrap/qwen", "qwen3.8-27b-int4")
        escaped["providers"]["custom"][0]["models"][0]["ownedBy"] = owner
        validate(args.engine, args.connection, image, isolated_overlay(render(escaped)[0]))
    print("PASS: actual-image canonical escaping, Unicode separators and literal escape sequences")
    # Validate every example's actual rendered overlays without constructing
    # unrelated GCP credential filters or requiring any real provider secret.
    for fixture in [None, "examples/values-openai.yaml", "examples/values-anthropic.yaml", "examples/values-multi-provider.yaml",
                    "examples/values-external-postgres.yaml", "examples/values-qos.yaml"]:
        for document in render(fixture=fixture):
            minimal = isolated_overlay(document)
            validate(args.engine, args.connection, image, minimal)
        print("PASS: rendered overlays: " + (fixture or "defaults"))


if __name__ == "__main__":
    main()
