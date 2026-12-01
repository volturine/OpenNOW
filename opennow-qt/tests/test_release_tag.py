from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "opennow-qt/packaging"))
from verify_release_tag import highest_published_release, require_newer_than_published, verify_tag


class ReleaseTagTest(unittest.TestCase):
    repository = "OpenCloudGaming/OpenNOW"
    tag = "v1.2.3"
    commit = "a" * 40

    def reference(self, kind="commit", sha=None, tag=None):
        return {"ref": "refs/tags/" + (tag or self.tag),
                "object": {"type": kind, "sha": sha or self.commit}}

    def verify(self, responses):
        with patch("verify_release_tag.subprocess.run") as run:
            run.side_effect = [subprocess.CompletedProcess([], 0, json.dumps(value))
                               for value in responses]
            verify_tag(self.repository, self.tag, self.commit)
            return run

    def test_absent_tag_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "does not exist"):
            self.verify([[]])
        with self.assertRaisesRegex(ValueError, "does not exist"):
            self.verify([[self.reference(tag="v1.2.30")]])

    def test_matching_lightweight_and_nested_annotated_tags(self):
        self.verify([[self.reference()]])
        run = self.verify([[self.reference("tag", "b" * 40)],
                           {"object": {"type": "tag", "sha": "c" * 40}},
                           {"object": {"type": "commit", "sha": self.commit}}])
        self.assertEqual(run.call_args_list[1].args[0],
                         ["gh", "api", f"repos/{self.repository}/git/tags/" + "b" * 40])
        self.assertEqual(run.call_args.kwargs["timeout"], 30)

    def test_wrong_commit_never_passes(self):
        for responses in ([[self.reference(sha="b" * 40)]],
                          [[self.reference("tag", "b" * 40)],
                           {"object": {"type": "commit", "sha": "c" * 40}}]):
            with self.subTest(responses=responses):
                with self.assertRaisesRegex(ValueError, "does not match"):
                    self.verify(responses)

    def test_invalid_targets_and_excessive_nesting_fail_closed(self):
        for responses in ([{}], [[None]], [[self.reference(), self.reference()]],
                          [[{"ref": "refs/tags/" + self.tag}]],
                          [[self.reference(sha="invalid")]], [[self.reference("tree")]],
                          [[self.reference("tag")], {}],
                          [[self.reference("tag")]] + [{"object": self.reference("tag")["object"]}] * 16):
            with self.subTest(responses=responses):
                with self.assertRaises(ValueError):
                    self.verify(responses)

    def test_github_failures_are_not_treated_as_absent_tags(self):
        for failure in (OSError("missing gh"), subprocess.TimeoutExpired("gh", 30),
                        subprocess.CalledProcessError(1, "gh")):
            with self.subTest(failure=failure):
                with patch("verify_release_tag.subprocess.run", side_effect=failure):
                    with self.assertRaisesRegex(ValueError, "Could not read"):
                        verify_tag(self.repository, self.tag, self.commit)

    def test_invalid_arguments_do_not_reach_github(self):
        for repository, tag, commit in (("owner/repo/extra", self.tag, self.commit),
                                        (self.repository, "refs/tags/v1.2.3", self.commit),
                                        (self.repository, self.tag, "main")):
            with patch("verify_release_tag.subprocess.run") as run:
                with self.assertRaises(ValueError):
                    verify_tag(repository, tag, commit)
                run.assert_not_called()

    @staticmethod
    def release(tag, draft=False, prerelease=False):
        return {"tag_name": tag, "draft": draft, "prerelease": prerelease}

    def newer(self, tag, pages):
        with patch("verify_release_tag.subprocess.run",
                   return_value=subprocess.CompletedProcess([], 0, json.dumps(pages))) as run:
            require_newer_than_published(self.repository, tag)
            return run

    def test_highest_published_release_ignores_drafts_prereleases_and_other_tags(self):
        pages = [[self.release("v1.2.3"), self.release("v1.10.0", draft=True)],
                 [self.release("v1.9.0", prerelease=True), self.release("v1.4.0"),
                  self.release("v1.0.6-nightly.5.1", prerelease=True), self.release("v01.9.9"),
                  self.release("v2.0.0-rc.1"), self.release("latest")]]
        self.assertEqual(highest_published_release(pages), (1, 4, 0))
        self.assertIsNone(highest_published_release([[]]))
        for invalid in ({}, [{}], [[{"tag_name": "v1.0.0"}]], [[self.release(1)]]):
            with self.subTest(invalid=invalid):
                with self.assertRaises(ValueError):
                    highest_published_release(invalid)

    def test_release_must_be_newer_than_every_published_release(self):
        pages = [[self.release("v1.4.0"), self.release("v1.10.0")]]
        run = self.newer("v1.10.1", pages)
        self.assertEqual(run.call_args.args[0],
                         ["gh", "api", f"repos/{self.repository}/releases?per_page=100", "--paginate", "--slurp"])
        self.newer("v2.0.0", pages)
        self.newer("v1.0.0", [[]])
        for tag in ("v1.10.0", "v1.9.9", "v1.4.1"):
            with self.subTest(tag=tag):
                with self.assertRaisesRegex(ValueError, "not newer than the published release v1.10.0"):
                    self.newer(tag, pages)

    def test_newer_check_fails_closed(self):
        for tag in ("v1.2", "v01.2.3", "1.2.3", "v1.2.3-rc.1"):
            with self.subTest(tag=tag):
                with patch("verify_release_tag.subprocess.run") as run:
                    with self.assertRaises(ValueError):
                        require_newer_than_published(self.repository, tag)
                    run.assert_not_called()
        with patch("verify_release_tag.subprocess.run", side_effect=subprocess.CalledProcessError(1, "gh")):
            with self.assertRaisesRegex(ValueError, "Could not read published releases"):
                require_newer_than_published(self.repository, "v9.9.9")


class ReleaseTagWorkflowTest(unittest.TestCase):
    def test_tag_identity_is_checked_before_creating_and_publishing_releases(self):
        workflow = (ROOT / ".github/workflows/qt-release.yml").read_text()
        before_create, remaining = workflow.split("gh release create", 1)
        before_publish = remaining.split("gh release edit", 1)[0]
        self.assertIn("verify_release_tag.py", before_create)
        self.assertIn("verify_release_tag.py", before_publish)
        self.assertIn("--verify-tag", before_publish)
        for flag in ("--allow-missing", "--create-missing", "--target"):
            self.assertNotIn(flag, workflow)

    def test_wrong_or_moved_tags_cannot_publish_a_release(self):
        for name, steps in (("qt-release.yml", ("Upload as draft before publishing the complete release",)),):
            workflow = (ROOT / ".github/workflows" / name).read_text()
            scripts = []
            for step in steps:
                entry = workflow.split(f"      - name: {step}\n", 1)[1].split("      - name:", 1)[0]
                scripts.append(textwrap.dedent(entry.split("        run: |\n", 1)[1]))
            # The pushed tag must already name the source commit and must not move before publishing.
            for existing, move, published, succeeds in (
                    (None, False, [], False), ("a" * 40, False, [], True),
                    ("a" * 40, False, ["v1.2.2", "v0.9.0"], True), ("a" * 40, False, ["v1.2.3"], False),
                    ("a" * 40, False, ["v1.10.0"], False), ("b" * 40, False, [], False),
                    ("a" * 40, True, [], False)):
                with self.subTest(workflow=name, existing=existing, move=move, published=published):
                    with tempfile.TemporaryDirectory() as directory:
                        root = Path(directory)
                        (root / "bin").mkdir()
                        (root / "release").mkdir()
                        (root / "release/fixture").write_bytes(b"fixture")
                        (root / "opennow-qt/packaging").mkdir(parents=True)
                        (root / "opennow-qt/packaging/verify_release_tag.py").symlink_to(
                            ROOT / "opennow-qt/packaging/verify_release_tag.py")
                        state = root / "state.json"
                        state.write_text(json.dumps({"tag": existing, "move": move, "draft": None,
                                                     "published": published}))
                        gh = root / "bin/gh"
                        gh.write_text("#!/usr/bin/env python3\n" + textwrap.dedent('''
                            import json
                            import os
                            from pathlib import Path
                            import sys
                            path = Path(os.environ["GH_FIXTURE_STATE"])
                            state = json.loads(path.read_text())
                            args = sys.argv[1:]
                            if args[0] == "api":
                                assert "--method" not in args, args
                                if "/releases?" in args[1]:
                                    print(json.dumps([[{"tag_name": tag, "draft": False, "prerelease": False}
                                                       for tag in state["published"]]]))
                                else:
                                    assert args[1].endswith("/git/matching-refs/tags/v1.2.3"), args
                                    print(json.dumps([] if state["tag"] is None else [{
                                        "ref": "refs/tags/v1.2.3",
                                        "object": {"type": "commit", "sha": state["tag"]}}]))
                            elif args[:2] == ["release", "create"]:
                                assert "--verify-tag" in args, args
                                state["draft"] = True
                                if state["move"]:
                                    state["tag"] = "b" * 40
                            elif args[:2] == ["release", "edit"]:
                                state["draft"] = False
                            else:
                                raise SystemExit("Unexpected fixture command")
                            path.write_text(json.dumps(state))
                        '''))
                        gh.chmod(0o700)
                        result = subprocess.run(["bash", "-euo", "pipefail", "-c", "\n".join(scripts)],
                                                cwd=root, capture_output=True, text=True,
                                                env={**os.environ, "PATH": str(root / "bin") + os.pathsep + os.environ["PATH"],
                                                     "GH_FIXTURE_STATE": str(state), "RELEASE_VERSION": "1.2.3",
                                                     "SOURCE_SHA": "a" * 40, "GITHUB_REPOSITORY": "fixture/fixture"})
                        self.assertEqual(result.returncode == 0, succeeds, result.stderr)
                        published = json.loads(state.read_text())
                        self.assertEqual(published["draft"] is False, succeeds)
                        if succeeds:
                            self.assertEqual(published["tag"], "a" * 40)


if __name__ == "__main__":
    unittest.main()
