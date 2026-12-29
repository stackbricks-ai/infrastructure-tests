"""What happens when someone changes jobs or leaves, and what the administrator can see."""
import json, os
from site_client import HERE, call, login, ok

S = json.loads((HERE / "state.json").read_text()); U, F = S["users"], S["files"]
admin = login(os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"]); dan = login(U["dan"]["email"], U["dan"]["password"])
read = lambda t, f: call("GET", f"/api/v1/files/{F[f]}/data/content", t)
out = {}
def say(k, v): out[k] = v; print(f"{k}: {v}", flush=True)
say("engineer opens an engineering file", read(dan, "e01.md")[0])
ok("POST", f"/api/v1/groups/id/{S['groups']['engineering']}/users/remove", admin, {"user_ids": [U["dan"]["id"]]})
say("same file right after he leaves the group, same sign-in", read(dan, "e01.md")[0])
say("general file, still allowed", read(dan, "g01.md")[0])
s, t = call("POST", f"/api/v1/users/{U['dan']['id']}/update", admin, {"role": "pending", "name": "Dan", "email": U["dan"]["email"], "profile_image_url": "/user.png"})
say("administrator blocks his account", s)
say("general file with his old sign-in after the block", read(dan, "g01.md")[0])
say("new sign-up from outside", call("POST", "/api/v1/auths/signup", None, {"name": "x", "email": "x@x.example", "password": "Abcdefgh123456"})[0])
say("staff call the model past the assistant", call("POST", "/ollama/api/chat", login(U["ana"]["email"], U["ana"]["password"]), {"model": os.environ["MODEL"], "messages": [{"role": "user", "content": "hi"}], "stream": False})[0])
say("administrator opens the manager's private chat", call("GET", f"/api/v1/chats/{S['elena_chat']}", admin)[0])
say("administrator lists the manager's chats", call("GET", f"/api/v1/chats/list/user/{U['elena']['id']}", admin)[0])
say("administrator opens a management file", read(admin, "m05.md")[0])
(HERE / "results" / "people.json").write_text(json.dumps(out, indent=1))
