import base64
import importlib.util
import io
import os
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "testflight_external", "scripts/asc_beta.py"
)
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)


class External(unittest.TestCase):
    def setUp(self):
        self.env = patch.dict(
            os.environ,
            {
                "MODE": "prepare",
                "VERSION": "1.0.0",
                "BUILD": "1",
                "BETA_CONTACT_FIRST": "testfirst",
                "BETA_CONTACT_LAST": "testlast",
                "BETA_CONTACT_PHONE": "placeholder",
                "BETA_CONTACT_EMAIL": "qa@example.invalid",
                "LINK_PUBLIC_KEY": "",
            },
            clear=True,
        )
        self.env.start()
        self.addCleanup(self.env.stop)
        self.state = "READY_FOR_BETA_SUBMISSION"
        self.groups = []
        self.info = []
        self.text = []
        self.reviews = []
        self.members = []
        self.detail = {"id": "d", "type": "betaAppReviewDetails", "attributes": {}}
        self.writes = []

    def fake(self, verb, path, payload=None, **kwargs):
        if verb == "GET":
            if path == "apps/" + app.APP:
                return {"attributes": {"bundleId": app.BUNDLE}}
            if path == "builds":
                return [{"attributes": {"processingState": "VALID"}, "id": "buildid"}]
            if path.endswith("buildBetaDetail"):
                return {"attributes": {"externalBuildState": self.state}}
            if path.endswith("betaAppReviewDetail"):
                return self.detail
            if path.endswith("relationships/builds"):
                return self.members
            if path.startswith("betaGroups/"):
                return self.groups[-1]
            for key, value in [
                ("betaGroups", self.groups),
                ("betaAppLocalizations", self.info),
                ("betaBuildLocalizations", self.text),
            ]:
                if path.endswith(key):
                    return value
        self.writes.append(path)
        if verb == "PATCH":
            item = next(
                x
                for x in [self.detail] + self.groups + self.info + self.text
                if path == x["type"] + "/" + x["id"]
            )
            item["attributes"].update(payload["attributes"])
            return item
        if verb == "POST":
            if path.endswith("relationships/builds"):
                self.members += payload
                return None
            for key, value in [
                ("betaGroups", self.groups),
                ("betaAppLocalizations", self.info),
                ("betaBuildLocalizations", self.text),
                ("betaAppReviewSubmissions", self.reviews),
            ]:
                if path == key:
                    payload["id"] = str(len(value) + 1)
                    if key == "betaAppReviewSubmissions":
                        self.state = "WAITING_FOR_BETA_REVIEW"
                        payload["attributes"] = {
                            "betaReviewState": "WAITING_FOR_REVIEW"
                        }
                    value.append(payload)
                    return payload
        raise AssertionError(path)

    def task(self):
        with (
            patch.object(app, "call", side_effect=self.fake),
            redirect_stdout(io.StringIO()) as out,
        ):
            app.main()
        self.assertNotIn("qa@example.invalid", out.getvalue())
        self.assertNotIn("testfirst", out.getvalue())

    def test_status(self):
        os.environ["MODE"] = "status"
        self.task()
        self.assertFalse(self.writes)

    def test_no_disclosure(self):
        self.task()
        self.assertNotIn("feedbackEmail", self.info[0]["attributes"])
        self.assertEqual(len(self.groups), 2)
        os.environ["MODE"] = "submit"
        with self.assertRaises(SystemExit):
            self.task()
        self.assertFalse(self.reviews)

    def test_repeat(self):
        os.environ.update(MODE="submit", USE_CONTACT="true")
        self.task()
        self.writes.clear()
        self.task()
        self.assertEqual(self.writes, [])
        self.assertEqual(len(self.members), 1)
        self.assertEqual(len(self.reviews), 1)

    def test_separate_mail(self):
        os.environ["BETA_FEEDBACK_EMAIL"] = "test@example.invalid"
        self.task()
        self.assertEqual(
            self.info[0]["attributes"]["feedbackEmail"], "test@example.invalid"
        )
        self.assertEqual(
            self.detail["attributes"]["contactEmail"], "qa@example.invalid"
        )

    def test_link_sealed(self):
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding, rsa

        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        os.environ["LINK_PUBLIC_KEY"] = base64.b64encode(
            key.public_key().public_bytes(
                serialization.Encoding.DER,
                serialization.PublicFormat.SubjectPublicKeyInfo,
            )
        ).decode()
        link = "https://testflight.apple.com/join/EXAMPLE"
        with redirect_stdout(io.StringIO()) as out:
            app.report_link({"attributes": {"publicLink": link}})
        self.assertNotIn("EXAMPLE", out.getvalue())
        self.assertEqual(
            key.decrypt(
                base64.b64decode(out.getvalue().split("Sealed invitation: ")[1]),
                padding.OAEP(
                    mgf=padding.MGF1(hashes.SHA256()),
                    algorithm=hashes.SHA256(),
                    label=None,
                ),
            ).decode(),
            link,
        )


if __name__ == "__main__":
    unittest.main()
