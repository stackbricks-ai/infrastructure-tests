"""Writes the invented company directory with random passwords: realm.json for Keycloak and people.json for the test."""
import json, pathlib, secrets, sys
HERE = pathlib.Path(__file__).parent; client_secret = sys.argv[1]
PEOPLE = {"ioana": ["general"], "paul": ["general", "engineering"], "vera": ["general", "engineering", "management"], "sara": ["general", "engineering"], "noah": ["everyone", "general", "engineering"], "tim": [], "fake": ["general"]}
MAIL = {"fake": "elena@ventidemo.example"}   # somebody in the directory with the address of an existing local account
pw = {p: secrets.token_urlsafe(16) for p in PEOPLE}
mail = lambda p: MAIL.get(p, f"{p}@ventidemo.example")
realm = {"realm": "ventidemo", "enabled": True, "sslRequired": "none", "groups": [{"name": g} for g in ("everyone", "general", "engineering", "management", "assistant-administrators")],
         "users": [{"username": p, "email": mail(p), "emailVerified": True, "enabled": True, "firstName": p.title(), "lastName": "Test", "groups": [f"/{g}" for g in gs], "credentials": [{"type": "password", "value": pw[p], "temporary": False}]} for p, gs in PEOPLE.items()],
         "clients": [{"clientId": "assistant", "enabled": True, "protocol": "openid-connect", "publicClient": False, "secret": client_secret, "standardFlowEnabled": True, "directAccessGrantsEnabled": False, "redirectUris": ["https://assistant.test:8443/*"],
                      "attributes": {"backchannel.logout.url": "http://assistant:8080/oauth/backchannel-logout", "backchannel.logout.session.required": "true"},
                      "protocolMappers": [{"name": "groups", "protocol": "openid-connect", "protocolMapper": "oidc-group-membership-mapper", "config": {"claim.name": "groups", "full.path": "false", "id.token.claim": "true", "access.token.claim": "true", "userinfo.token.claim": "true"}}]}]}
(HERE / "realm.json").write_text(json.dumps(realm, indent=1)); (HERE / "people.json").write_text(json.dumps({p: {"email": mail(p), "password": pw[p]} for p in PEOPLE}))
