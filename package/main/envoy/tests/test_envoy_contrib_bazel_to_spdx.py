"""Regression tests for the Envoy contrib SBOM generator."""

import importlib.util
import unittest
from pathlib import Path

from test_envoy_bazel_to_spdx import no_source, run_quiet

bin_dir = Path(__file__).resolve().parents[1] / "bin"
script = bin_dir / "envoy-contrib-bazel-to-spdx.py"
if not script.is_file():
    # The contrib build mounts its generator at the shared suite's path.
    script = bin_dir / "envoy-bazel-to-spdx.py"
spec = importlib.util.spec_from_file_location("envoy_contrib_bazel_to_spdx", script)
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

# Reconstructed query output using the pinned Envoy v1.39.6 Bazel metadata.
VPP_COMMIT = "85abefb55ee931fa4e45c0b6a9fc8c43118651b3"
VPP_URL = f"https://github.com/FDio/vpp/archive/{VPP_COMMIT}.tar.gz"
VPP_QUERY = f"""\
http_archive(
    name = "vpp-vcl",
    urls = ["{VPP_URL}"],
    strip_prefix = "vpp-{VPP_COMMIT}",
)
"""
VCL_ARCHIVES = ("libsvm.a", "libvppcom.a", "libvppinfra.a")


def vcl_aquery(*archives):
    files = ", ".join(f"bazel-out/k8-opt/bin/contrib/vcl/source/external/{a}" for a in archives)
    return (
        "action 'Linking contrib/exe/envoy-static'\n"
        "  Target: //contrib/exe:envoy-static\n"
        f"  Inputs: [{files}]\n"
    )


class VppTest(unittest.TestCase):
    def test_generated_vcl_libraries_identify_one_pinned_vpp_component(self):
        self.assertEqual(tool.ENVOY_TARGET, "//contrib/exe:envoy-static")
        repositories = run_quiet(tool.parse_repository_calls, VPP_QUERY)
        deps = run_quiet(tool.parse_aquery_output, vcl_aquery(*VCL_ARCHIVES), repositories)
        self.assertEqual(deps, ["vpp-vcl"])
        package = run_quiet(
            tool.resolve_dependency, deps[0], repositories, {}, no_source, no_source
        )
        self.assertEqual(package["purl"], f"pkg:github/FDio/vpp@{VPP_COMMIT}")
        self.assertEqual(package["download"], VPP_URL)

    def test_generated_vcl_library_without_repository_metadata_still_fails(self):
        deps = run_quiet(tool.parse_aquery_output, vcl_aquery("libvppcom.a"), {})
        with self.assertRaisesRegex(tool.SbomError, "vpp-vcl: no repository metadata"):
            run_quiet(tool.resolve_components, deps, {}, {}, no_source, no_source)
