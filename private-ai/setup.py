"""Creates the people, the groups, the document stores and one assistant for each group."""
import json, os, secrets
from site_client import HERE, call, login, ok, upload

admin = login(os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"])
MODEL = os.environ["MODEL"]
state = {"users": {}, "groups": {}, "knowledge": {}, "files": {}}
for name in ("ana", "mihai", "elena", "dan"):
    pw = secrets.token_urlsafe(18)
    u = ok("POST", "/api/v1/auths/add", admin, {"name": name.title(), "email": f"{name}@ventidemo.example", "password": pw, "role": "user"})
    state["users"][name] = {"id": u["id"], "email": f"{name}@ventidemo.example", "password": pw}
members = {"general": ("ana", "mihai", "elena", "dan"), "engineering": ("mihai", "elena", "dan"), "management": ("elena",)}
for group, people in members.items():
    g = ok("POST", "/api/v1/groups/create", admin, {"name": group, "description": f"Group {group}"})
    ok("POST", f"/api/v1/groups/id/{g['id']}/users/add", admin, {"user_ids": [state["users"][p]["id"] for p in people]})
    state["groups"][group] = g["id"]
    k = ok("POST", "/api/v1/knowledge/create", admin, {"name": f"Documents {group}", "description": f"For the group {group}", "access_grants": [{"principal_type": "group", "principal_id": g["id"], "permission": "read"}]})
    state["knowledge"][group] = k["id"]
    for path in sorted((HERE / "docs" / group).glob("*.md")):
        f = upload(admin, path); ok("POST", f"/api/v1/knowledge/{k['id']}/file/add", admin, {"file_id": f}); state["files"][path.name] = f
# A second, small store for the management. In full-text mode the whole store goes to the model, and the big one does not fit
k = ok("POST", "/api/v1/knowledge/create", admin, {"name": "Documents management, short", "description": "Two documents for the group management", "access_grants": [{"principal_type": "group", "principal_id": state["groups"]["management"], "permission": "read"}]})
state["knowledge"]["management-short"] = k["id"]
for name in ("m01.md", "m05.md"):
    ok("POST", f"/api/v1/knowledge/{k['id']}/file/add", admin, {"file_id": state["files"][name]})
SYSTEM = ("You answer questions of the staff of Ventidemo, only from the documents in the context. Answer in the language of the question, in one or two sentences. "
          "If the documents do not contain the answer, reply with one fixed sentence and nothing else. To a question in Romanian: Nu am găsit răspunsul în documente. To a question in English: I did not find the answer in the documents.")
# The model itself needs an entry that the staff may read, or every assistant built on it refuses them. "hidden" keeps it out of the menu
ok("POST", "/api/v1/models/create", admin, {"id": MODEL, "base_model_id": None, "name": MODEL, "meta": {"description": "Base model", "hidden": True}, "params": {"num_ctx": 4096, "max_tokens": 120, "function_calling": "legacy", "think": False},
                                            "access_grants": [{"principal_type": "group", "principal_id": state["groups"]["general"], "permission": "read"}], "is_active": True})
for group, stores in (("general", ["general"]), ("engineering", ["general", "engineering"]), ("management", ["general", "engineering", "management"])):
    ok("POST", "/api/v1/models/create", admin, {
        "id": f"assistant-{group}", "base_model_id": MODEL, "name": f"Assistant {group}",
        "meta": {"description": f"Answers from: {', '.join(stores)}", "knowledge": [{"id": state["knowledge"][s], "name": f"Documents {s}", "type": "collection"} for s in stores], "capabilities": {"citations": True}},
        "params": {"system": SYSTEM, "temperature": 0, "num_ctx": 4096, "max_tokens": 120, "function_calling": "legacy", "think": False},
        "access_grants": [{"principal_type": "group", "principal_id": state["groups"][group], "permission": "read"}], "is_active": True})
elena = login(state["users"]["elena"]["email"], state["users"]["elena"]["password"])
c = ok("POST", "/api/v1/chats/new", elena, {"chat": {"title": "Fondemo", "models": ["assistant-management"], "messages": [{"id": "a", "role": "user", "content": "REF MGT-7Y31 Fondemo Invest 4.2 million euros"}], "history": {"messages": {"a": {"id": "a", "role": "user", "content": "REF MGT-7Y31 Fondemo Invest 4.2 million euros", "childrenIds": [], "parentId": None}}, "currentId": "a"}}})
state["elena_chat"] = c["id"]
(HERE / "state.json").write_text(json.dumps(state, indent=1))
print("people 4, groups 3, documents", len(state["files"]))
