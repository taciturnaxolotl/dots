"""Bring the media apps' own settings in line with `atelier.media`, over their APIs.

usage: media.py PLAN diff|apply

Changes only what differs, never deletes, and names what isn't declared. Each app stands alone, so one being down
leaves the rest to go on. A secret is {"_secret": "/path"}, which systemd passes in as a credential.
"""

import json
import os
import pathlib
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

CREDENTIALS = pathlib.Path(os.environ["CREDENTIALS_DIRECTORY"])
DRY = sys.argv[2] != "apply"
# What turns off the things that have no switch of their own.
OFF = {"applications": {"syncLevel": "disabled"}, "indexerProxy": {"tags": []}}
changes = 0


def is_secret(value):
    return isinstance(value, dict) and "_secret" in value


def reveal(value):
    return (CREDENTIALS / value["_secret"].replace("/", "_")).read_text().strip() if is_secret(value) else value


class Api:
    def __init__(self, name, base, headers):
        self.name, self.base, self.headers = name, base, headers

    def note(self, text):
        print(f"{self.name}: {text}", flush=True)

    def say(self, text):
        global changes
        changes += 1
        self.note(f"{'would ' if DRY else ''}{text}")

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
    """What in `wanted` isn't so in `live`, told without giving secrets away, and whether the app hides one, so that
    there is no telling."""
    told, hidden = [], False
    for key, value in wanted.items():
        have = live.get(key)
        if not is_secret(value):
            if have != value:
                told.append(f"{key} {have!r} -> {value!r}")
        elif isinstance(have, str) and re.fullmatch(r"\*+", have):
            hidden = True
        elif have != reveal(value):
            told.append(f"{key} (secret)")
    return told, hidden


def merge(api, what, path, wanted, save):
    """One settings object. An app ignores a name it doesn't know, so what was saved is read back."""
    live = api.get(path)
    told, _ = differences(live, wanted)
    if not told:
        return
    api.say(f"set {what}: {', '.join(told)}")
    save({**live, **{k: reveal(v) for k, v in wanted.items()}})
    if not DRY:
        left, _ = differences(api.get(path), wanted)
        if left:
            raise RuntimeError(f"{what} didn't take {', '.join(left)}")


def items(api, version, kind, declared):
    """Things built from a schema: an indexer goes by its definition, the rest by the name we give them."""
    by, schema_by = ("definitionName",) * 2 if kind == "indexer" else ("name", "implementation")
    path = f"/api/{version}/{kind}"
    live = {item[by]: item for item in api.get(path)}
    schemas = tags = None
    for name, want in declared.items():
        want = dict(want)
        fields, schema, events = want.pop("fields"), want.pop("schema", name), want.pop("events", None)
        if "tags" in want:
            if tags is None:
                tags = {tag["label"]: tag["id"] for tag in api.get(f"/api/{version}/tag")}
            for label in want["tags"]:
                if label not in tags:
                    api.say(f"add tag {label}")
                    tags[label] = (api.call("POST", f"/api/{version}/tag", {"label": label}) or {"id": -1})["id"]
            want["tags"] = [tags[label] for label in want["tags"]]
        have, new = live.get(name), name not in live
        if new:
            schemas = schemas or {s[schema_by]: s for s in api.get(f"{path}/schema")}
            if schema not in schemas:
                raise ValueError(f"no {kind} called {schema}")
            have = dict(schemas[schema])
            if by == "name":
                have["name"] = name
            if kind == "indexer":
                # The sync profile Prowlarr comes with.
                have["appProfileId"] = min(p["id"] for p in api.get(f"/api/{version}/appprofile"))
        if events is not None:
            known = [key for key in have if re.match("on[A-Z]", key)]
            want.update({key: key in events for key in {*known, *events}})
        values = {field["name"]: field.get("value") for field in have["fields"]}
        unknown = (want.keys() - have.keys()) | (fields.keys() - values.keys())
        if unknown:
            raise ValueError(f"{kind} {name} has no {', '.join(sorted(unknown))}")
        (top, _), (inner, hidden) = differences(have, want), differences(values, fields)
        if new:
            api.say(f"add {kind} {have['name']}")
        elif top or inner:
            api.say(f"change {kind} {have['name']}: {', '.join(top + inner)}")
        elif not hidden:
            continue
        # A hidden secret may have changed, so it is sent every time.
        have.update(want)
        for field in have["fields"]:
            if field["name"] in fields:
                field["value"] = reveal(fields[field["name"]])
        if new:
            # Refused while what it points at is down, unless it is off; turning it on isn't checked.
            off = OFF.get(kind) or {key: False for key in have if key == "enable" or re.match("on[A-Z]", key)}
            have["id"] = (api.call("POST", f"{path}?forceSave=true", {**have, **off}) or {"id": 0})["id"]
        api.call("PUT", f"{path}/{have['id']}?forceSave=true", have)
    for name in live.keys() - declared.keys():
        api.note(f"{kind} {live[name]['name']} isn't declared, left alone")


def arr(api, version, plan):
    for page, wanted in plan.get("settings", {}).items():
        path = f"/api/{version}/config/{page}"
        merge(api, page, path, wanted, lambda body, path=path: api.call("PUT", f"{path}/{body['id']}", body))
    if plan.get("rootFolder"):
        folders = {f["path"].rstrip("/") for f in api.get(f"/api/{version}/rootfolder")}
        if plan["rootFolder"] not in folders:
            api.say(f"add root folder {plan['rootFolder']}")
            api.call("POST", f"/api/{version}/rootfolder", {"path": plan["rootFolder"]})
        for folder in folders - {plan["rootFolder"]}:
            api.note(f"root folder {folder} isn't declared, left alone")
    for kind in ("downloadclient", "notification", "applications", "indexerProxy", "indexer"):
        if kind in plan:
            items(api, version, kind, plan[kind])


def seerr(api, plan):
    for app, wanted in plan.items():
        live = next((s for s in api.get(f"/api/v1/settings/{app}") if s["isDefault"] and not s["is4k"]), None)
        if live is None:
            raise RuntimeError(f"no default {app} server yet, finish Seerr's setup first")
        profiles = {p["name"]: p["id"] for p in api.get(f"/api/v1/service/{app}/{live['id']}")["profiles"]}
        for key, profile in list(wanted.items()):
            if key.endswith("ProfileName"):
                if profile not in profiles:
                    raise ValueError(f"{app} has no quality profile {profile}, only {', '.join(profiles)}")
                wanted[key.replace("Name", "Id")] = profiles[profile]
        told, _ = differences(live, wanted)
        if told:
            api.say(f"change {app}: {', '.join(told)}")
            api.call("PUT", f"/api/v1/settings/{app}/{live['id']}", {k: v for k, v in {**live, **wanted}.items() if k != "id"})


def bazarr(api, plan):
    path = "/api/system/settings"
    live = api.get(path)
    form, told = {}, []
    for section, wanted in plan["settings"].items():
        for key, value in wanted.items():
            value = reveal(value)
            if live.get(section, {}).get(key) != value:
                told.append(f"{section}.{key}")
                # An empty list has to be said, or the form leaves the field out.
                form[f"settings-{section}-{key}"] = str(value).lower() if isinstance(value, bool) else value if value != [] else ""

    codes = plan["languages"]
    if codes:
        languages = {language["code2"]: language for language in api.get("/api/system/languages")}
        if set(codes) - languages.keys():
            raise ValueError(f"no language {', '.join(sorted(set(codes) - languages.keys()))}")
        enabled = {code for code, language in languages.items() if language["enabled"]}
        if not set(codes) <= enabled:
            form["languages-enabled"] = sorted(enabled | set(codes))
            told.append("languages")
        title = " + ".join(languages[code]["name"] for code in codes)
        profiles = api.get("/api/system/languages/profiles")
        profile = next((p["profileId"] for p in profiles if p["name"] == title), None)
        if profile is None:
            profile = max((p["profileId"] for p in profiles), default=0) + 1
            off = {"forced": "False", "hi": "False", "audio_exclude": "False", "audio_only_include": "False"}
            made = {"profileId": profile, "name": title, "cutoff": None, "mustContain": [], "mustNotContain": [], "originalFormat": None, "tag": None,
                    "items": [{"id": n, "language": code, **off} for n, code in enumerate(codes, 1)]}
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
        saved = api.get(path)
        missed = [f"{s}.{k}" for s, wanted in plan["settings"].items() for k, v in wanted.items() if saved.get(s, {}).get(k) != reveal(v)]
        if missed and not DRY:
            raise RuntimeError(f"settings didn't take {', '.join(missed)}")
    if codes:
        for kind, key, parameter in (("series", "sonarrSeriesId", "seriesid"), ("movies", "radarrId", "radarrid")):
            bare = [item[key] for item in api.get(f"/api/{kind}")["data"] if item["profileId"] is None]
            if bare:
                api.say(f"give {len(bare)} {kind} the {title} profile")
                api.call("POST", f"/api/{kind}", form={parameter: bare, "profileid": [profile] * len(bare)})


def jellyfin(api, plan):
    live = {library["Name"]: library for library in api.get("/Library/VirtualFolders")}
    for name, wanted in plan["libraries"].items():
        if name not in live:
            api.say(f"add library {name}")
            query = {"name": name, "collectionType": wanted["type"], "paths": wanted["paths"], "refreshLibrary": "false"}
            api.call("POST", f"/Library/VirtualFolders?{urllib.parse.urlencode(query, doseq=True)}", {"LibraryOptions": {}})
            continue
        if live[name]["CollectionType"] != wanted["type"]:
            raise RuntimeError(f"library {name} is {live[name]['CollectionType']}, which can only be changed by making it again")
        for path in sorted(set(wanted["paths"]) - set(live[name]["Locations"])):
            api.say(f"add {path} to library {name}")
            api.call("POST", "/Library/VirtualFolders/Paths?refreshLibrary=false", {"Name": name, "PathInfo": {"Path": path}})
        for path in sorted(set(live[name]["Locations"]) - set(wanted["paths"])):
            api.note(f"{path} in library {name} isn't declared, left alone")

    encoding = "/System/Configuration/encoding"
    merge(api, "encoding", encoding, plan["encoding"], lambda body: api.call("POST", encoding, body))

    if plan["plugins"]:
        installed = {plugin["Name"]: plugin["Id"] for plugin in api.get("/Plugins")}
        for name, wanted in plan["plugins"].items():
            if name not in installed:
                raise RuntimeError(f"plugin {name} isn't loaded, restart Jellyfin")
            path = f"/Plugins/{installed[name]}/Configuration"
            merge(api, name, path, wanted, lambda body, path=path: api.call("POST", path, body))

    tasks = {task["Key"]: task for task in api.get("/ScheduledTasks")}
    for key, trigger in plan["tasks"].items():
        if tasks[key]["Triggers"] != [trigger]:
            api.say(f"schedule {tasks[key]['Name']}: {tasks[key]['Triggers']} -> {trigger}")
            api.call("POST", f"/ScheduledTasks/{tasks[key]['Id']}/Triggers", [trigger])


failed = False
for name, app in json.loads(pathlib.Path(sys.argv[1]).read_text()).items():
    try:
        key = reveal(app["apiKey"])
        if name == "jellyfin":
            jellyfin(Api(name, app["url"], {"Authorization": f'MediaBrowser Token="{key}"'}), app["plan"])
        elif name == "seerr":
            seerr(Api(name, app["url"], {"X-Api-Key": key}), app["plan"])
        elif name == "bazarr":
            bazarr(Api(name, app["url"], {"X-API-KEY": key}), app["plan"])
        else:
            arr(Api(name, app["url"], {"X-Api-Key": key}), "v1" if name == "prowlarr" else "v3", app["plan"])
    except Exception as error:
        failed = True
        print(f"{name}: FAILED {type(error).__name__}: {error}", file=sys.stderr, flush=True)
if not failed and not changes:
    print("nothing to change")
sys.exit(failed)
