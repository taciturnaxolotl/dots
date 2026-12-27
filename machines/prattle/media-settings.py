"""Bring the media apps' own settings in line with media-settings.nix, over their APIs.

Changes only what differs and never deletes: anything undeclared is named in the log instead.
Each app stands alone, so one being down leaves the rest to go on. Secrets are {"_secret": "NAME"},
read from the credentials directory. --dry-run says what would change.
"""

import json
import os
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

CREDENTIALS = pathlib.Path(os.environ["CREDENTIALS_DIRECTORY"])
DRY = "--dry-run" in sys.argv
# What the arrs answer in place of a secret, and take back as "unchanged".
MASK = "********"


def secret(name):
    path = CREDENTIALS / name
    if path.exists():
        return path.read_text().strip()
    for line in (CREDENTIALS / "env").read_text().splitlines():
        key, _, value = line.partition("=")
        if key == name:
            return value.strip()
    raise KeyError(f"no secret {name}")


def is_secret(value):
    return isinstance(value, dict) and "_secret" in value


def reveal(value):
    return secret(value["_secret"]) if is_secret(value) else value


class Api:
    def __init__(self, name, base, headers):
        self.name, self.base, self.headers = name, base, headers

    def say(self, text):
        print(f"{self.name}: {'would ' if DRY else ''}{text}", flush=True)

    def call(self, method, path, body=None, form=None):
        if DRY and method != "GET":
            return None
        headers, data = dict(self.headers), None
        if form is not None:
            data = urllib.parse.urlencode(form, doseq=True).encode()
        elif body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(self.base + path, data, headers, method=method)
        for attempt in range(6):
            try:
                with urllib.request.urlopen(request, timeout=60) as response:
                    text = response.read()
                    return json.loads(text) if text else None
            except urllib.error.HTTPError as error:
                # Starting up, or its database is busy.
                if error.code in (500, 503) and attempt < 5:
                    time.sleep(10)
                    continue
                raise RuntimeError(f"{method} {path}: {error.code} {error.read()[:400]!r}") from None
            except urllib.error.URLError:
                if attempt == 5:
                    raise
                time.sleep(10)

    def get(self, path):
        return self.call("GET", path)


def differences(live, wanted):
    """What in `wanted` isn't so in `live`; a masked secret can't be compared."""
    return {k: v for k, v in wanted.items() if not is_secret(v) and live.get(k) != v}


def describe(live, changed):
    return ", ".join(f"{k} {live.get(k)!r} -> {v!r}" for k, v in changed.items())


def merge(api, path, wanted):
    """A single settings object."""
    live = api.get(path)
    changed = differences(live, wanted)
    if changed:
        api.say(f"set {path.rsplit('/', 1)[-1]}: {describe(live, changed)}")
        api.call("PUT", f"{path}/{live['id']}", {**live, **changed})


def tag_ids(api, version, labels):
    known = {tag["label"]: tag["id"] for tag in api.get(f"/api/{version}/tag")}
    for label in labels:
        if label not in known:
            api.say(f"add tag {label}")
            made = api.call("POST", f"/api/{version}/tag", {"label": label})
            known[label] = made["id"] if made else -1
    return [known[label] for label in labels]


def items(api, version, kind, declared, schema_key):
    """Named things built from a schema: indexers, proxies, notifications. A secret goes along on creation and
    with any other change, as the app never shows the one it has."""
    path = f"/api/{version}/{kind}"
    live = {item["name"]: item for item in api.get(path)}
    schemas = None
    for want in declared:
        want = dict(want)
        name, fields, schema = want["name"], want.pop("fields", {}), want.pop("schema")
        if "tags" in want:
            want["tags"] = tag_ids(api, version, want["tags"])
        have = live.get(name)
        if have is None:
            schemas = schemas or {s[schema_key]: s for s in api.get(f"{path}/schema")}
            have, method, target = dict(schemas[schema]), "POST", path
            api.say(f"add {kind} {name}")
        else:
            method, target = "PUT", f"{path}/{have['id']}"
            values = {field["name"]: field.get("value") for field in have["fields"]}
            unknown = fields.keys() - values.keys()
            if unknown:
                raise ValueError(f"{kind} {name} has no field {', '.join(sorted(unknown))}")
            top, inner = differences(have, want), differences(values, fields)
            lost = [k for k, v in fields.items() if is_secret(v) and values.get(k) in (None, "")]
            if not (top or inner or lost):
                continue
            told = [describe(have, top), describe(values, inner), *(f"{k} set" for k in lost)]
            api.say(f"change {kind} {name}: {', '.join(t for t in told if t)}")
        have.update({k: reveal(v) for k, v in want.items()})
        for field in have["fields"]:
            if field["name"] in fields:
                field["value"] = reveal(fields[field["name"]])
        api.call(method, f"{target}?forceSave=true", have)
    for name in live.keys() - {want["name"] for want in declared}:
        print(f"{api.name}: {kind} {name} isn't declared, left alone", flush=True)


def arr(name, config):
    api = Api(name, config["url"], {"X-Api-Key": secret(f"{name}.api-key")})
    version = config["version"]
    for kind, wanted in config.get("settings", {}).items():
        merge(api, f"/api/{version}/config/{kind}", wanted)
    folders = {f["path"].rstrip("/") for f in api.get(f"/api/{version}/rootfolder")} if "rootFolders" in config else set()
    for folder in config.get("rootFolders", []):
        if folder not in folders:
            api.say(f"add root folder {folder}")
            api.call("POST", f"/api/{version}/rootfolder", {"path": folder})
    for kind, schema_key in (("indexerProxy", "implementation"), ("indexer", "definitionName"), ("notification", "implementation")):
        if kind in config:
            items(api, version, kind, config[kind], schema_key)


def seerr(name, config):
    api = Api(name, config["url"], {"X-Api-Key": secret("seerr.api-key")})
    for app, wanted in config["servers"].items():
        arr_api = Api(app, wanted["url"], {"X-Api-Key": secret(f"{app}.api-key")})
        profiles = {p["name"]: p["id"] for p in arr_api.get("/api/v3/qualityprofile")}
        settings = dict(wanted["settings"])
        for prefix in ("active", "activeAnime"):
            if f"{prefix}ProfileName" in settings:
                settings[f"{prefix}ProfileId"] = profiles[settings[f"{prefix}ProfileName"]]
        live = next((s for s in api.get(f"/api/v1/settings/{app}") if s["isDefault"]), None)
        if live is None:
            raise RuntimeError(f"no default {app} server set up yet")
        changed = differences(live, settings)
        if changed:
            api.say(f"change {app}: {describe(live, changed)}")
            body = {k: v for k, v in {**live, **changed}.items() if k != "id"}
            api.call("PUT", f"/api/v1/settings/{app}/{live['id']}", body)


def bazarr(name, config):
    api = Api(name, config["url"], {"X-API-KEY": secret("bazarr.api-key")})
    path = "/api/system/settings"
    live = api.get(path)
    form, told = {}, []
    for section, wanted in config["settings"].items():
        for key, value in wanted.items():
            value = reveal(value)
            if live[section].get(key) != value:
                told.append(f"{section}.{key}")
                form[f"settings-{section}-{key}"] = str(value).lower() if isinstance(value, bool) else value
    profile = config["profile"]
    profiles = api.get("/api/system/languages/profiles")
    enabled = {language["code2"] for language in api.get("/api/system/languages") if language["enabled"]}
    if not set(config["languages"]) <= enabled:
        form["languages-enabled"] = sorted(enabled | set(config["languages"]))
        told.append("languages")
    if profile["name"] not in {p["name"] for p in profiles}:
        profile["profileId"] = max((p["profileId"] for p in profiles), default=0) + 1
        # The list replaces every profile there is, so the others go along.
        form["languages-profiles"] = json.dumps([*profiles, profile])
        told.append(f"language profile {profile['name']}")
    else:
        profile["profileId"] = next(p["profileId"] for p in profiles if p["name"] == profile["name"])
    for kind in ("serie", "movie"):
        if live["general"].get(f"{kind}_default_profile") != profile["profileId"] or not live["general"][f"{kind}_default_enabled"]:
            form[f"settings-general-{kind}_default_profile"] = profile["profileId"]
            form[f"settings-general-{kind}_default_enabled"] = "true"
            told.append(f"{kind} default profile")
    if form:
        api.say(f"set {', '.join(told)}")
        api.call("POST", path, form=form)
    for kind, key, parameter in (("series", "sonarrSeriesId", "seriesid"), ("movies", "radarrId", "radarrid")):
        bare = [item[key] for item in api.get(f"/api/{kind}")["data"] if item["profileId"] is None]
        if bare:
            api.say(f"give {len(bare)} {kind} the {profile['name']} profile")
            api.call("POST", f"/api/{kind}", form={parameter: bare, "profileid": [profile["profileId"]] * len(bare)})


def jellyfin(name, config):
    api = Api(name, config["url"], {"Authorization": f'MediaBrowser Token="{secret("JELLYFIN_API_KEY")}"'})
    live = {library["Name"]: library for library in api.get("/Library/VirtualFolders")}
    for library, wanted in config["libraries"].items():
        if library not in live:
            api.say(f"add library {library}")
            query = urllib.parse.urlencode({"name": library, "collectionType": wanted["type"], "paths": wanted["paths"], "refreshLibrary": "false"}, doseq=True)
            api.call("POST", f"/Library/VirtualFolders?{query}", {"LibraryOptions": {}})
            continue
        for path in set(wanted["paths"]) - set(live[library]["Locations"]):
            api.say(f"add {path} to library {library}")
            api.call("POST", "/Library/VirtualFolders/Paths?refreshLibrary=false", {"Name": library, "PathInfo": {"Path": path}})
    tasks = {task["Key"]: task for task in api.get("/ScheduledTasks")}
    for key, triggers in config["tasks"].items():
        if key not in tasks:
            print(f"{name}: no task {key}, is its plugin loaded?", flush=True)
        elif tasks[key]["Triggers"] != triggers:
            api.say(f"schedule {key}: {tasks[key]['Triggers']} -> {triggers}")
            api.call("POST", f"/ScheduledTasks/{tasks[key]['Id']}/Triggers", triggers)


KINDS = {"arr": arr, "seerr": seerr, "bazarr": bazarr, "jellyfin": jellyfin}

failed = False
for app, settings in json.loads(pathlib.Path(sys.argv[1]).read_text()).items():
    try:
        KINDS[settings["kind"]](app, settings)
        print(f"{app}: done", flush=True)
    except Exception as error:
        failed = True
        print(f"{app}: FAILED {type(error).__name__}: {error}", file=sys.stderr, flush=True)
sys.exit(failed)
