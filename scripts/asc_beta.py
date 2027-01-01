"""Configure Beauty Repo external TestFlight using the Runway asc_beta.py API pattern."""
import re
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"

def die(msg, code=1):
    print(f"::error::{msg}")
    sys.exit(code)


def env(name):
    value = os.environ.get(name, "").strip()
    if not value:
        die(f"{name} is empty (repository secret missing?)")
    return value


def p8_pem():
    raw = env("ASC_KEY_P8_BASE64")
    pem = raw if "BEGIN PRIVATE KEY" in raw else base64.b64decode("".join(raw.split())).decode()
    if "BEGIN PRIVATE KEY" not in pem:
        die("ASC_KEY_P8_BASE64 is neither PEM nor base64 of a PEM")
    return pem.replace("\r\n", "\n").strip() + "\n"


def token():
    import jwt  # PyJWT

    now = int(time.time())
    return jwt.encode(
        {"iss": env("ASC_ISSUER_ID"), "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        p8_pem(),
        algorithm="ES256",
        headers={"kid": env("ASC_KEY_ID"), "typ": "JWT"},
    )



APP = "6855028204"
BUNDLE = "com.seventhwell.BeautyRepo"
GROUP = "Beauty Repo Beta"
DESCRIPTION = (
    "コスメとメイクを写真で記録する美容ノートです。腕の色見本の比較、写真でのメイク試着、"
    "コスメの開封日や在庫の管理、レポの下書きをお試しください。ログイン不要です。"
    "テスト版を削除する前に、残したい記録はバックアップしてください。"
)
ORIGINAL_NOTES = (
    "No account is required. From 今日 (Today), tap the profile at the top right, then "
    "サンプル入りノートへ and サンプル入りノートを開く to open the sample notebook. "
    "On 今日, choose メイクを試す to try looks on a sample image without granting camera access. "
    "You can also type a barcode manually. Photos and facial feature positions are processed on device "
    "for virtual makeup and are not used for identification. Drafts can be edited manually. "
    "The optional Apple Intelligence feature requires a supported device with Japanese enabled."
)
NOTES = (
    "No login required. To try makeup without camera access, open 今日 (Today), tap 写真編集 "
    "(Photo editing), then choose a portrait in サンプルで試す. To view a sample journal, "
    "tap the top-right profile icon in 今日 and choose サンプル入りノートへ. "
    "Barcodes can also be entered manually. Photos and facial feature positions are processed "
    "on the device for makeup placement, not identification. Reports can be edited manually. "
    "The optional Apple Intelligence feature requires a supported device with Japanese enabled."
)
WHAT = ("「今日」から「メイクを試す」を開き、目元・頬・リップの色や薄づきの仕上がりを確認してください。"
        "カメラ、バーコード検索、商品の開封日、写真の保存とレポ作成もお試しください。"
        "フィードバックに顔写真や個人情報は添付しないでください。")


def call(method, path, payload=None, **filters):
    url = API + "/v1/" + path
    if filters:
        url += "?" + urllib.parse.urlencode(filters)
    body = json.dumps({"data": payload}).encode() if payload is not None else None
    req = urllib.request.Request(url, data=body, method=method, headers={
        "Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as response:
            raw = response.read()
            return json.loads(raw)["data"] if raw else None
    except urllib.error.HTTPError as exc:
        # Never echo review contacts, links, or raw Apple error responses to public Actions logs.
        try:
            errors = json.loads(exc.read()).get("errors", [])
        except ValueError:
            errors = []
        details = [str(e.get("code", "")) + " " + str((e.get("source") or {}).get("pointer", "")) for e in errors]
        safe = [s for s in details if re.fullmatch(r"[A-Za-z0-9_. /-]{1,160}", s)]
        die(f"{method} {path} HTTP {exc.code} " + ", ".join(safe))


def get(path, **filters):
    return call("GET", path, **filters)


def create(kind, relation, parent, attrs=None):
    obj = {"type": kind, "relationships": {relation: {"data": {
        "type": relation + "s", "id": parent}}}}
    if attrs:
        obj["attributes"] = attrs
    return call("POST", kind, obj)


def patch(item, **attrs):
    changes = {k: v for k, v in attrs.items() if v != item["attributes"].get(k)}
    if not changes:
        return item
    kind, ident = item["type"], item["id"]
    return call("PATCH", f"{kind}/{ident}", {"id": ident, "type": kind, "attributes": changes})


def choose(items, **match):
    return next((item for item in items if all(item["attributes"].get(k) == v for k, v in match.items())), None)


def prepare_info(build):
    locs = get(f"apps/{APP}/betaAppLocalizations", limit=100)
    ja = choose(locs, locale="ja")
    attrs = ja["attributes"] if ja else {}
    feedback = attrs.get("feedbackEmail") or os.getenv("BETA_FEEDBACK_EMAIL", "").strip()
    if not feedback and os.getenv("USE_CONTACT") == "true":
        feedback = os.getenv("BETA_CONTACT_EMAIL", "").strip()
    info = {"description": attrs.get("description") or DESCRIPTION}
    if feedback:
        info["feedbackEmail"] = feedback
    if ja:
        patch(ja, **info)
    else:
        create("betaAppLocalizations", "app", APP, {**info, "locale": "ja"})

    text = choose(get(f"builds/{build}/betaBuildLocalizations", limit=100), locale="ja")
    if not text:
        create("betaBuildLocalizations", "build", build, {"locale": "ja", "whatsNew": WHAT})
    elif not text["attributes"].get("whatsNew"):
        patch(text, whatsNew=WHAT)

    detail = get(f"apps/{APP}/betaAppReviewDetail")
    attrs = detail["attributes"]
    fields = {"contactFirstName": "FIRST", "contactLastName": "LAST",
              "contactEmail": "EMAIL", "contactPhone": "PHONE"}
    contact = {k: attrs.get(k) or os.getenv("BETA_CONTACT_" + suffix, "").strip()
               for k, suffix in fields.items()}
    notes = attrs.get("notes")
    patch(detail, demoAccountRequired=False, notes=NOTES if not notes or notes == ORIGINAL_NOTES else notes,
          **{k: v for k, v in contact.items() if v})
    missing = [k for k, value in contact.items() if not value]
    if not feedback:
        missing.append("feedbackEmail")
    print("Test information:", "missing " + ", ".join(missing) if missing else "complete")
    return not missing


def report_link(group):
    # The workflow runs on a public repository. Return only an encrypted invitation to the operator.
    if not group:
        return
    attr = group["attributes"]
    link = attr.get("publicLink") or ""
    print("Public link enabled:", bool(attr.get("publicLinkEnabled")), "URL issued:", bool(link))
    key = os.getenv("LINK_PUBLIC_KEY", "").strip()
    if key and re.fullmatch(r"https://testflight\.apple\.com/join/[a-zA-Z0-9]+", link):
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding, rsa
        receiver = serialization.load_der_public_key(base64.b64decode(key, validate=True))
        if not isinstance(receiver, rsa.RSAPublicKey) or receiver.key_size < 2048:
            die("An RSA public key of 2048 bits or more is required")
        sealed = receiver.encrypt(link.encode(), padding.OAEP(mgf=padding.MGF1(hashes.SHA256()),
                                                            algorithm=hashes.SHA256(), label=None))
        print("Sealed invitation:", base64.b64encode(sealed).decode())


def replace_external(path, version, number, new_id):
    """Remove only the superseded external assignment. Never expire either build."""
    old = env("PREVIOUS_BUILD")
    if not re.fullmatch(r"[0-9]{1,12}", old) or not re.fullmatch(r"[0-9]{1,12}", number) or int(old) >= int(number):
        die("Expected a lower previous build number")
    prior = get("builds", **{"filter[app]": APP, "filter[version]": old,
                             "filter[preReleaseVersion.version]": version,
                             "filter[preReleaseVersion.platform]": "IOS"})
    if len(prior) != 1 or prior[0]["id"] == new_id or prior[0]["attributes"]["version"] != old:
        die("Expected exactly one distinct previous iOS build")
    previous = prior[0]["id"]
    beta = f"builds/{previous}/buildBetaDetail"
    detail = get(beta)["attributes"]
    print("Previous external state:", detail.get("externalBuildState"))
    ids = {b["id"] for b in get(path + "/relationships/builds", limit=200)}
    if new_id not in ids:
        die("New build missing from the external group")
    if previous in ids:
        if detail.get("externalBuildState") != "WAITING_FOR_BETA_REVIEW":
            die("Previous build is no longer waiting for beta review")
        call("DELETE", path + "/relationships/builds", [{"type": "builds", "id": previous}])
    ids = {b["id"] for b in get(path + "/relationships/builds", limit=200)}
    if previous in ids or new_id not in ids:
        die("External group change not confirmed")
    print("Previous external assignment removed. New build assigned.")
    for i in range(6):
        detail = get(beta)["attributes"]
        if detail.get("externalBuildState") not in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"):
            break
        if i < 5:
            time.sleep(3)
    print("Previous states after reassignment:", detail.get("externalBuildState"), detail.get("internalBuildState"))


def main():
    mode = env("MODE")
    version, number = env("VERSION"), env("BUILD")
    if mode not in ("status", "prepare", "submit", "replace") or not re.fullmatch(r"[0-9.]{1,24}", version) or not number.isdigit():
        die("Check mode, version, and build")
    app = get(f"apps/{APP}")
    if app["attributes"]["bundleId"] != BUNDLE:
        die("Unexpected app identifier")
    builds = get("builds", **{"filter[app]": APP, "filter[version]": number,
                             "filter[preReleaseVersion.version]": version,
                             "filter[preReleaseVersion.platform]": "IOS"})
    if len(builds) != 1 or builds[0]["attributes"]["processingState"] != "VALID" or builds[0]["attributes"].get("expired"):
        die("Expected one valid, unexpired iOS build")
    bid = builds[0]["id"]
    beta_path = f"builds/{bid}/buildBetaDetail"
    state = get(beta_path)["attributes"].get("externalBuildState")
    print("Build:", version, number, "External state:", state)
    groups = get(f"apps/{APP}/betaGroups", limit=200)
    internal = choose(groups, isInternalGroup=True)
    group = choose(groups, name=GROUP, isInternalGroup=False)
    if mode == "status":
        print("Internal group:", bool(internal), "external group:", bool(group))
        report_link(group)
        return
    if state in ("BETA_REJECTED", "EXPIRED", "MISSING_EXPORT_COMPLIANCE", "NOT_APPLICABLE", "PROCESSING_EXCEPTION"):
        die("Check the external build state in App Store Connect")
    if mode == "replace":
        if not group or not internal or state != "READY_FOR_BETA_SUBMISSION":
            die("Expected existing groups and a new build ready for beta review")
        if not group["attributes"].get("publicLinkEnabled") or not prepare_info(bid):
            die("Review settings incomplete")
        replace_external("betaGroups/" + group["id"], version, number, bid)
        print("New build submission requested")
        submission = create("betaAppReviewSubmissions", "build", bid)
        print("Beta review:", submission["attributes"]["betaReviewState"])
        print("External state:", get(beta_path)["attributes"].get("externalBuildState"))
        return
    if not internal:
        create("betaGroups", "app", APP, {"name": "Internal", "isInternalGroup": True, "hasAccessToAllBuilds": True})
        print("Created internal group without invitations")
    if not group:
        group = create("betaGroups", "app", APP, {"name": GROUP, "isInternalGroup": False,
                       "feedbackEnabled": True, "publicLinkEnabled": True, "publicLinkLimitEnabled": False})
        print("Created external group")
    path = "betaGroups/" + group["id"]
    ready = prepare_info(bid)
    members = get(path + "/relationships/builds", limit=200)
    if not any(item["id"] == bid for item in members):
        call("POST", path + "/relationships/builds", [{"type": "builds", "id": bid}])
    if not any(item["id"] == bid for item in get(path + "/relationships/builds", limit=200)):
        die("Group membership not yet confirmed")
    print("External build assigned")
    if not group["attributes"].get("publicLinkEnabled"):
        patch(group, publicLinkEnabled=True)
    report_link(get(path))
    if mode == "submit":
        if not ready:
            die("Complete the missing TestFlight information before beta review")
        state = get(beta_path)["attributes"].get("externalBuildState")
        if state == "READY_FOR_BETA_SUBMISSION":
            submission = create("betaAppReviewSubmissions", "build", bid)
            print("Beta review:", submission["attributes"]["betaReviewState"])
        elif state not in ("IN_BETA_TESTING", "READY_FOR_BETA_TESTING", "BETA_APPROVED",
                            "WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"):
            die("Verify beta review status before submitting")
    print("External state:", get(beta_path)["attributes"].get("externalBuildState"))


if __name__ == "__main__":
    main()
