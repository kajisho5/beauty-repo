import io
import os
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import asc_owner as owner


class Owner(unittest.TestCase):
    def setUp(self):
        self.email = "owner@example.invalid"
        self.users = [
            dict(
                attributes=dict(username=self.email, roles=["ADMIN", "ACCOUNT_HOLDER"])
            )
        ]
        self.tester = dict(
            id="tester-id", attributes=dict(email=self.email, state="INVITED")
        )
        self.members = []
        self.existing = []
        self.posts = []

    def get(self, path, **query):
        if path.endswith("/betaGroups"):
            return [
                dict(
                    id="internal",
                    attributes=dict(
                        isInternalGroup=True, name="Internal", hasAccessToAllBuilds=True
                    ),
                )
            ]
        if path.endswith("/builds"):
            return []
        if path.startswith("apps/"):
            return dict(attributes=dict(bundleId=owner.asc.BUNDLE))
        if path == "users":
            self.assertEqual(query["filter[roles]"], "ACCOUNT_HOLDER")
            return self.users
        if path == "betaTesters":
            self.assertEqual(query["filter[email]"], self.email)
            self.assertEqual(query["filter[apps]"], owner.asc.APP)
            return self.existing
        if path == "betaGroups/internal/betaTesters":
            return self.members
        self.fail(path)

    def post(self, method, path, payload):
        self.assertEqual(method, "POST")
        self.posts.append((path, payload))
        self.members.append(self.tester)

    def run_flow(self, invite=True):
        with (
            patch.object(owner.asc, "get", side_effect=self.get),
            patch.object(owner.asc, "call", side_effect=self.post),
            patch.dict(os.environ, INVITE=str(invite).lower()),
            redirect_stdout(io.StringIO()) as buf,
        ):
            owner.main()
        self.assertNotIn(self.email, buf.getvalue())

    def test_one_and_only_once(self):
        self.run_flow(False)
        self.assertFalse(self.posts)
        self.run_flow()
        self.run_flow()
        self.assertEqual(len(self.posts), 1)
        self.assertEqual(self.posts[0][1]["attributes"], {"email": self.email})

    def test_existing(self):
        self.existing.append(self.tester)
        self.run_flow()
        self.assertEqual(
            self.posts,
            [
                (
                    "betaGroups/internal/relationships/betaTesters",
                    [dict(type="betaTesters", id="tester-id")],
                )
            ],
        )

    def test_never_invite_admin_or_ambiguous_match(self):
        for users in [
            [],
            self.users * 2,
            [dict(attributes=dict(username=self.email, roles=["ADMIN"]))],
        ]:
            self.users = users
            with self.assertRaises(SystemExit):
                self.run_flow()
        self.assertFalse(self.posts)


if __name__ == "__main__":
    unittest.main()
