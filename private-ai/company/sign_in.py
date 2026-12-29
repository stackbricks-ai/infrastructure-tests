"""Sign-in with the company account: who gets in, what they may read, and when access ends."""
import json, os, pathlib, re, sys, time, urllib.parse, urllib.request
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from playwright.sync_api import sync_playwright
from site_client import BASE, HERE, call, login
S = json.loads((HERE / "state.json").read_text()); F = S["files"]; P = json.loads((HERE / "company/people.json").read_text()); D = "http://login.test:8080"; out = []
FILE = {"general": "g01.md", "engineering": "e01.md", "management": "m05.md"}


def say(what, value, expected=None):
    out.append({"what": what, "result": value, "expected": expected}); print(f"{what}: {value}" + (f"   <-- expected {expected}" if expected is not None and value != expected else ""), flush=True)


chrome = sync_playwright().start().chromium.launch(channel="chrome")


def company_sign_in(who):
    """A real Chrome opens the assistant, is sent to the directory, types the password and comes back. Returns the open window or None."""
    page = chrome.new_context(ignore_https_errors=True, locale="en-GB", viewport={"width": 1280, "height": 860}).new_page()
    page.goto(BASE + "/oauth/oidc/login"); page.fill("#username", who); page.fill("#password", P[who]["password"]); page.click("#kc-login")
    for _ in range(40):
        page.wait_for_timeout(500)
        if "/error" in page.url or "error=" in page.url or "login.test" in page.url and page.locator("#input-error, .kc-feedback-text, .pf-m-danger, #kc-error-message").count():
            break
        if any(c["name"] == "token" for c in page.context.cookies(BASE)):
            page.wait_for_timeout(1500); return page, page.url[:140]
    body = " ".join(page.inner_text("body").split())[:200]; page.context.close(); return None, page.url[:160] + " | " + body


def status(page, path):
    """The status that this window gets for a page of the assistant, with its own cookies."""
    for _ in range(3):
        try:
            return page.evaluate("async p => (await fetch(p, {credentials: 'same-origin'})).status", path)
        except Exception as e:   # the window was just moving to another page
            last = str(e)[:100]; page.wait_for_timeout(1500)
    return last


def reads(t):
    return {g: status(t, f"/api/v1/files/{F[n]}/data/content") for g, n in FILE.items()}


def directory(method, path, body=None):
    q = urllib.request.Request(D + "/realms/master/protocol/openid-connect/token", urllib.parse.urlencode({"grant_type": "password", "client_id": "admin-cli", "username": os.environ["KC_BOOTSTRAP_ADMIN_USERNAME"], "password": os.environ["KC_BOOTSTRAP_ADMIN_PASSWORD"]}).encode())
    tok = json.load(urllib.request.urlopen(q))["access_token"]
    r = urllib.request.Request(D + "/admin/realms/ventidemo" + path, json.dumps(body).encode() if body is not None else None, {"Authorization": "Bearer " + tok, "Content-Type": "application/json"}, method=method)
    with urllib.request.urlopen(r) as x:
        t = x.read(); return json.loads(t) if t else x.status


ids = {u["username"]: u["id"] for u in directory("GET", "/users?max=50")}; gid = {g["name"]: g["id"] for g in directory("GET", "/groups")}; T = {}
Y, N = 200, 404
for who, expect in (("ioana", {"general": Y, "engineering": N, "management": N}), ("paul", {"general": Y, "engineering": Y, "management": N}), ("vera", {"general": Y, "engineering": Y, "management": Y}), ("sara", {"general": Y, "engineering": Y, "management": N})):
    T[who], where = company_sign_in(who); say(f"{who} signs in with the company account", bool(T[who]), True)
    if T[who]:
        say(f"{who} reads", reads(T[who]), expect)
    else:
        print("   ", where)
t, where = company_sign_in("tim"); say("someone in the directory without any group signs in", {"sign-in": bool(t), **(reads(t) if t else {})}); print("   ", where)
t, where = company_sign_in("fake"); say("a directory account with the address of an existing account takes it over", bool(t) and status(t, f"/api/v1/chats/{S['elena_chat']}") == 200, False); print("   ", where)

print("\n-- Paul leaves engineering, but stays in the company"); directory("DELETE", f"/users/{ids['paul']}/groups/{gid['engineering']}")
time.sleep(5); say("Paul reads an engineering file, still signed in from before", reads(T["paul"])["engineering"])
t, _ = company_sign_in("paul"); say("Paul after a new sign-in", reads(t) if t else None, {"general": Y, "engineering": N, "management": N})
say("Paul's sign-in from before, afterwards", reads(T["paul"])["engineering"], N)

print("\n-- Vera leaves the company: her account is switched off in the directory"); v = directory("GET", f"/users/{ids['vera']}"); directory("PUT", f"/users/{ids['vera']}", {**v, "enabled": False})
time.sleep(5); say("Vera reads a management file, still signed in from before", reads(T["vera"])["management"])
t, where = company_sign_in("vera"); say("Vera signs in again", bool(t), False)
say("the directory ends all her sign-ins", directory("POST", f"/users/{ids['vera']}/logout")); time.sleep(4)
say("Vera's sign-in from before, afterwards", reads(T["vera"])["management"], 401)

print("\n-- Sara loses all her groups, but her account stays on"); [directory("DELETE", f"/users/{ids['sara']}/groups/{gid[g]}") for g in ("general", "engineering")]
t, where = company_sign_in("sara"); say("Sara after a new sign-in", {"sign-in": bool(t), **(reads(t) if t else {})}); print("   ", where)
print("\n-- Noah is like Sara, but he also has a basic group that nobody loses")
T["noah"], _ = company_sign_in("noah"); say("Noah reads", reads(T["noah"]) if T["noah"] else None, {"general": Y, "engineering": Y, "management": N})
[directory("DELETE", f"/users/{ids['noah']}/groups/{gid[g]}") for g in ("general", "engineering")]
t, where = company_sign_in("noah"); say("Noah loses all his other groups and signs in again", bool(t), False); print("   ", where)
say("Noah reads a general file, still signed in from before", reads(T["noah"])["general"]); directory("POST", f"/users/{ids['noah']}/logout"); time.sleep(4); say("and after the directory ends his sign-ins", reads(T["noah"])["general"], 401)

print("\n-- What Ioana sees"); page = T["ioana"]
try:
    page.goto(BASE + "/?models=assistant-general&q=" + urllib.parse.quote("Cât este diurna pentru o deplasare în străinătate?")); page.wait_for_timeout(4000); page.locator("#chat-input").press("Enter"); page.wait_for_timeout(100000); page.screenshot(path=str(HERE / "results" / "answer.png")); print("    picture saved")
except Exception as e:
    print("    no picture:", str(e)[:200])
admin = login(os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"])
s, x = call("GET", "/api/v1/users/", admin); U = json.loads(x); U = U.get("users", U) if isinstance(U, dict) else U
for u in U:
    g = json.loads(call("GET", f"/api/v1/users/{u['id']}/groups", admin)[1]); print("   ", u["email"], u["role"], [z.get("name") for z in g] if isinstance(g, list) else str(g)[:80])
(HERE / "results" / "sign-in.json").write_text(json.dumps(out, indent=1)); print("RESULT sign-in:", sum(o["expected"] is not None and o["result"] != o["expected"] for o in out), "results differ from what we expected")
