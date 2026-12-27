"""Bring the media apps' own settings in line with `atelier.media`, over their APIs.

Changes only what differs. Each app stands alone, so one being down leaves the rest to go on. A secret is
{"_secret": "NAME"}, a systemd credential. With --dry-run it only says what would change.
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
# What was declared before, by app and kind, so pruning never touches anything added by hand.
STATE = pathlib.Path(os.environ.get("STATE_DIRECTORY", "/var/lib/media-settings")) / "declared.json"
DRY = "--dry-run" in sys.argv

declared_before = json.loads(STATE.read_text()) if STATE.exists() else {}
changes = 0


def is_secret(value):
    return isinstance(value, dict) and "_secret" in value


def reveal(value):
    return (CREDENTIALS / value["_secret"]).read_text().strip() if is_secret(value) else value


class Api:
    def __init__(self, name, base, headers):
        self.name, self.base, self.headers, self.tags = name, base, headers, None

    def say(self, text):
        global changes
        changes += 1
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
    if api.tags is None:
        api.tags = {tag["label"]: tag["id"] for tag in api.get(f"/api/{version}/tag")}
    known = api.tags
    for label in labels:
        if label not in known:
            api.say(f"add tag {label}")
            made = api.call("POST", f"/api/{version}/tag", {"label": label})
            known[label] = made["id"] if made else -1
    return [known[label] for label in labels]


def items(api, version, kind, declared, schema_key, prune):
    """Named things built from a schema. One without a name goes by its schema, of which there is one. A secret goes
    along on creation and with any other change, as the app never shows the one it has."""
    path = f"/api/{version}/{kind}"
    live = api.get(path)
    schemas, names = None, set()
    for want in declared:
        want = dict(want)
        fields, schema = want.pop("fields", {}), want.pop("schema")
        if "tags" in want:
            want["tags"] = tag_ids(api, version, want["tags"])
        if "syncProfile" in want:
            profiles = {p["name"]: p["id"] for p in api.get(f"/api/{version}/appprofile")}
            want["appProfileId"] = profiles[want.pop("syncProfile")]
        have = next((x for x in live if (x["name"] == want["name"] if "name" in want else x[schema_key] == schema)), None)
        if have is None:
            schemas = schemas or {s[schema_key]: s for s in api.get(f"{path}/schema")}
            if schema not in schemas:
                raise ValueError(f"no {kind} called {schema}")
            have, method, target = dict(schemas[schema]), "POST", path
        else:
            method, target = "PUT", f"{path}/{have['id']}"
        name = want.get("name") or have["name"]
        names.add(name)
        values = {field["name"]: field.get("value") for field in have["fields"]}
        unknown = fields.keys() - values.keys()
        if unknown:
            raise ValueError(f"{kind} {name} has no field {', '.join(sorted(unknown))}")
        if method == "POST":
            api.say(f"add {kind} {name}")
        else:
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
        if method == "POST" and have.get("enable"):
            # A new one is refused while its site is down, unless it is off; turning it on isn't checked.
            made = api.call(method, f"{target}?forceSave=true", {**have, "enable": False})
            method, target = "PUT", f"{path}/{made['id'] if made else 0}"
            have["id"] = made["id"] if made else 0
        api.call(method, f"{target}?forceSave=true", have)

    remembered = declared_before.setdefault(api.name, {})
    ours = set(remembered.get(kind, []))
    for item in live:
        if item["name"] in names:
            continue
        if prune and item["name"] in ours:
            api.say(f"remove {kind} {item['name']}")
            api.call("DELETE", f"{path}/{item['id']}")
            ours.discard(item["name"])
        else:
            print(f"{api.name}: {kind} {item['name']} isn't declared, left alone", flush=True)
    remembered[kind] = sorted(names | (ours & {item["name"] for item in live}))


def arr(name, config):
    api = Api(name, config["url"], {"X-Api-Key": reveal(config["apiKey"])})
    version = config["version"]
    for kind, wanted in config["settings"].items():
        merge(api, f"/api/{version}/config/{kind}", wanted)
    if config["rootFolders"]:
        folders = {f["path"].rstrip("/") for f in api.get(f"/api/{version}/rootfolder")}
        for folder in config["rootFolders"]:
            if folder.rstrip("/") not in folders:
                api.say(f"add root folder {folder}")
                api.call("POST", f"/api/{version}/rootfolder", {"path": folder})
    for kind, schema_key in (("indexerProxy", "implementation"), ("indexer", "definitionName"), ("notification", "implementation")):
        if kind in config:
            items(api, version, kind, config[kind], schema_key, config["prune"])


def seerr(name, config):
    api = Api(name, config["url"], {"X-Api-Key": reveal(config["apiKey"])})
    for app, wanted in config["servers"].items():
        settings = dict(wanted["settings"])
        if any(key.endswith("ProfileName") for key in settings):
            arr_api = Api(app, wanted["url"], {"X-Api-Key": reveal(wanted["apiKey"])})
            profiles = {p["name"]: p["id"] for p in arr_api.get("/api/v3/qualityprofile")}
            for prefix in ("active", "activeAnime"):
                profile = settings.get(f"{prefix}ProfileName")
                if profile is not None:
                    if profile not in profiles:
                        raise ValueError(f"{app} has no quality profile {profile}, only {', '.join(profiles)}")
                    settings[f"{prefix}ProfileId"] = profiles[profile]
        live = next((s for s in api.get(f"/api/v1/settings/{app}") if s["isDefault"]), None)
        if live is None:
            raise RuntimeError(f"no default {app} server yet, finish Seerr's setup first")
        changed = differences(live, settings)
        if changed:
            api.say(f"change {app}: {describe(live, changed)}")
            body = {k: v for k, v in {**live, **changed}.items() if k != "id"}
            api.call("PUT", f"/api/v1/settings/{app}/{live['id']}", body)


def bazarr(name, config):
    api = Api(name, config["url"], {"X-API-KEY": reveal(config["apiKey"])})
    path = "/api/system/settings"
    live = api.get(path)
    form, told = {}, []
    for section, wanted in config["settings"].items():
        for key, value in wanted.items():
            value = reveal(value)
            if live.get(section, {}).get(key) != value:
                told.append(f"{section}.{key}")
                # An empty list has to be said, or the form leaves the field out.
                form[f"settings-{section}-{key}"] = str(value).lower() if isinstance(value, bool) else value if value != [] else ""

    languages = {language["code2"]: language for language in api.get("/api/system/languages")}
    unknown = set(config["languages"]) - languages.keys()
    if unknown:
        raise ValueError(f"no language {', '.join(sorted(unknown))}")
    if config["languages"]:
        enabled = {code for code, language in languages.items() if language["enabled"]}
        if not set(config["languages"]) <= enabled:
            form["languages-enabled"] = sorted(enabled | set(config["languages"]))
            told.append("languages")
        title = " + ".join(languages[code]["name"] for code in config["languages"])
        profiles = api.get("/api/system/languages/profiles")
        profile = next((p["profileId"] for p in profiles if p["name"] == title), None)
        if profile is None:
            profile = max((p["profileId"] for p in profiles), default=0) + 1
            off = {"forced": "False", "hi": "False", "audio_exclude": "False", "audio_only_include": "False"}
            made = {"profileId": profile, "name": title, "cutoff": None, "mustContain": [], "mustNotContain": [], "originalFormat": None, "tag": None,
                    "items": [{"id": n, "language": code, **off} for n, code in enumerate(config["languages"], 1)]}
            # The list replaces every profile there is, so the others go along.
            form["languages-profiles"] = json.dumps([*profiles, made])
            told.append(f"language profile {title}")
        for kind in ("serie", "movie"):
            if live["general"].get(f"{kind}_default_profile") != profile or not live["general"][f"{kind}_default_enabled"]:
                form[f"settings-general-{kind}_default_profile"] = profile
                form[f"settings-general-{kind}_default_enabled"] = "true"
                told.append(f"{kind} default profile")
    if form:
        api.say(f"set {', '.join(told)}")
        api.call("POST", path, form=form)
    if config["languages"]:
        for kind, key, parameter in (("series", "sonarrSeriesId", "seriesid"), ("movies", "radarrId", "radarrid")):
            bare = [item[key] for item in api.get(f"/api/{kind}")["data"] if item["profileId"] is None]
            if bare:
                api.say(f"give {len(bare)} {kind} the {title} profile")
                api.call("POST", f"/api/{kind}", form={parameter: bare, "profileid": [profile] * len(bare)})


def jellyfin(name, config):
    api = Api(name, config["url"], {"Authorization": f'MediaBrowser Token="{reveal(config["apiKey"])}"'})
    live = {library["Name"]: library for library in api.get("/Library/VirtualFolders")}
    for library, wanted in config["libraries"].items():
        if library not in live:
            api.say(f"add library {library}")
            query = {"name": library, "paths": wanted["paths"], "refreshLibrary": "false"}
            if wanted["type"] != "mixed":
                query["collectionType"] = wanted["type"]
            api.call("POST", f"/Library/VirtualFolders?{urllib.parse.urlencode(query, doseq=True)}", {"LibraryOptions": {}})
            continue
        for path in sorted(set(wanted["paths"]) - set(live[library]["Locations"])):
            api.say(f"add {path} to library {library}")
            api.call("POST", "/Library/VirtualFolders/Paths?refreshLibrary=false", {"Name": library, "PathInfo": {"Path": path}})
    tasks = {task["Key"]: task for task in api.get("/ScheduledTasks")}
    for key, triggers in config["tasks"].items():
        if key not in tasks:
            raise ValueError(f"no scheduled task {key}, is its plugin installed?")
        if tasks[key]["Triggers"] != triggers:
            api.say(f"schedule {key}: {tasks[key]['Triggers']} -> {triggers}")
            api.call("POST", f"/ScheduledTasks/{tasks[key]['Id']}/Triggers", triggers)


KINDS = {"arr": arr, "seerr": seerr, "bazarr": bazarr, "jellyfin": jellyfin}

failed = False
for app, settings in json.loads(pathlib.Path(sys.argv[1]).read_text()).items():
    try:
        KINDS[settings["kind"]](app, settings)
    except Exception as error:
        failed = True
        print(f"{app}: FAILED {type(error).__name__}: {error}", file=sys.stderr, flush=True)
if not DRY:
    STATE.write_text(json.dumps(declared_before, indent=2))
if not failed and not changes:
    print("nothing to change")
sys.exit(failed)
