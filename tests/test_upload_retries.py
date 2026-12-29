"""Verify publication markers around read-only preparation, delivery and confirmation."""
import socket
import unittest
from unittest.mock import MagicMock, Mock, patch
from urllib.error import HTTPError, URLError

from support import COMMIT, publish, wago
from test_publish import FakeGitHub, OTHER


class UploadRetryTests(unittest.TestCase):
    tag = "curseforge-v1.2.3-beta.1"
    pending = tag + "-pending"

    def send(self, github, operation):
        with patch.object(publish, "gh", github):
            publish.upload_once("owner/repo", self.tag, COMMIT, operation)

    def http_error(self, status):
        result = HTTPError("https://example.test", status, "HTTP error", {}, None)
        self.addCleanup(result.close)
        return result

    def check_failure(self, failure, *, started, ambiguous):
        github = FakeGitHub()

        def operation(before_send):
            if started:
                before_send()
            raise failure

        with self.assertRaises(type(failure)):
            self.send(github, operation)
        retry = Mock()
        if ambiguous:
            self.assertEqual(github.tags, {self.pending: COMMIT})
            with self.assertRaisesRegex(ValueError, "earlier upload"):
                self.send(github, retry)
            retry.assert_not_called()
        else:
            self.assertEqual(github.tags, {})
            self.send(github, retry)
            retry.assert_called_once()
            self.assertEqual(github.tags, {self.tag: COMMIT})

    def test_read_only_failures_allow_the_first_post(self):
        for error in (TimeoutError(), ValueError("no game versions"), self.http_error(500), OSError("read failed")):
            with self.subTest(error=error):
                self.check_failure(error, started=False, ambiguous=False)

    def test_rejected_post_and_failed_connection_can_retry(self):
        for error in (self.http_error(403), self.http_error(422), self.http_error(429),
                      URLError(ConnectionRefusedError()), URLError(socket.gaierror())):
            with self.subTest(error=error):
                self.check_failure(error, started=True, ambiguous=False)

    def test_uncertain_delivery_keeps_the_pending_tag(self):
        for error in (self.http_error(500), self.http_error(503), self.http_error(408), TimeoutError(),
                      URLError(TimeoutError()), URLError("reply lost"), ValueError("unexpected reply"),
                      UnicodeDecodeError("utf-8", b"\xff", 0, 1, "invalid response")):
            with self.subTest(error=error):
                self.check_failure(error, started=True, ambiguous=True)

    def test_completed_tag_must_match_the_release_commit(self):
        github = FakeGitHub(tags={self.tag: OTHER})
        upload = Mock()
        with self.assertRaisesRegex(ValueError, "another commit"):
            self.send(github, upload)
        upload.assert_not_called()
        self.assertEqual(github.tags, {self.tag: OTHER})
        self.assertEqual(github.writes, [])

    def test_another_uploader_finishes_before_the_reservation(self):
        github = FakeGitHub()
        upload = Mock()
        create = publish.create_tag

        def finish_first(repo, tag, commit):
            if tag == self.pending:
                github.tags[self.tag] = COMMIT
            create(repo, tag, commit)

        with patch.object(publish, "create_tag", side_effect=finish_first):
            self.send(github, upload)
        upload.assert_not_called()
        self.assertEqual(github.tags, {self.tag: COMMIT})
        self.assertEqual(github.writes, [("create", self.pending), ("delete", self.pending)])

    def test_manually_recovered_annotated_tag_is_compared_to_its_commit(self):
        ref = {"object": {"type": "tag", "sha": OTHER}}
        with patch.object(publish, "lookup", side_effect=[ref, {"sha": COMMIT}]) as lookup:
            self.assertTrue(publish.upload_recorded("owner/repo", self.tag, COMMIT))
        self.assertEqual(lookup.call_args.args[0], f"repos/owner/repo/commits/{self.tag}")

    def test_wago_needs_confirmation_of_creation_even_when_a_page_loads(self):
        github = FakeGitHub()
        tag = "wago-v1.2.3-beta.1"
        response = MagicMock()
        response.__enter__.return_value.status = 200
        response.__enter__.return_value.read.return_value = b"ok"

        def upload(before_send):
            wago.upload("project", "key", "file.zip", "notes", "1.2.3", ["12.1.0"], before_send=before_send)

        with patch.object(publish, "gh", github), \
                patch.object(wago, "known_patches", return_value={"retail": ["12.1.0"]}), \
                patch.object(wago.uploads, "multipart", return_value=(b"content", "multipart/form-data")), \
                patch.object(wago.uploads.urllib.request, "urlopen", return_value=response) as post, \
                self.assertRaisesRegex(ValueError, "Expected HTTP 201"):
            publish.upload_once("owner/repo", tag, COMMIT, upload)
        post.assert_called_once()
        self.assertEqual(github.tags, {tag + "-pending": COMMIT})


if __name__ == "__main__":
    unittest.main()
