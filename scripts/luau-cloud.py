"""SYFER Factory Core: runs the studio-only Luau specs on Roblox's servers through Open Cloud Luau Execution
(factory/CLOUD.md in the Factory, "Studio-only checks"). For cloud sessions, which have no Studio; it works on the PC too.

    python scripts/luau-cloud.py --universe <id> --place <id> [--version <n>] [--only ASpec,BSpec] [--dry-run]

1. Builds the tests place (test.project.json) as a model, build/cloud-tests.rbxm: one Folder per service.
2. Sends it as the binary input of a Luau Execution task against an existing place version (the latest by default).
   The model goes to the storage URL Roblox returns (an Amazon S3 host), so an environment that allows only listed
   domains must list that host as well as apis.roblox.com.
   The task's script moves the branch's code into the services, in place of the published code, requires the tests
   Runner and returns Runner.run({ studioOnly = true }). Nothing in the place is saved or published.
3. Prints the task's logs and the Runner's summary, and exits 1 when a spec failed or the task did.

The API key (owner's account, scope universe.place.luau-execution-session read and write, for this experience only) is
read from ROBLOX_LUAU_API_KEY. Where the cloud provider's proxy adds it instead (Claude's Network secrets), the variable
is unset and no key header is sent. A 401 or 403 stops the run: report it, never work around it. --dry-run builds the
model and prints what would be sent, without contacting Roblox.
"""

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://apis.roblox.com/cloud/v2/"
ROOT = Path(__file__).resolve().parent.parent

# Runs on Roblox's server copy of the place. Server and local scripts in the place do not start there and physics does
# not step, so only the given script runs, on the place's content.
TASK = r"""
local input = ...
local roots = game:GetService("SerializationService"):DeserializeInstancesAsync(input.BinaryInput)
local function merge(source, target)
	for _, child in ipairs(source:GetChildren()) do
		local existing = target:FindFirstChild(child.Name)
		if existing and child.ClassName == "Folder" and existing.ClassName ~= "Folder" then
			merge(child, existing) -- a container such as StarterPlayerScripts keeps its class
		else
			if existing then existing:Destroy() end
			child.Parent = target
		end
	end
end
for _, folder in ipairs(roots[1]:GetChildren()) do
	merge(folder, game:GetService(folder.Name))
end
local runner
for _, item in ipairs(game:GetService("ServerStorage"):GetDescendants()) do
	if item.Name == "Runner" and item:IsA("ModuleScript") then runner = item break end
end
assert(runner, "no tests Runner ModuleScript under ServerStorage")
local result = require(runner).run({ studioOnly = true, only = __ONLY__ })
return result.summary, result.failed
"""


def model_project():
    """The tests place as a model project: the root is a Folder holding one Folder per service."""
    project = json.loads((ROOT / "test.project.json").read_text(encoding="utf-8"))

    def rebase(node):
        node = dict(node)
        if isinstance(node.get("$path"), str):
            node["$path"] = "../" + node["$path"]
        elif isinstance(node.get("$path"), dict):
            node["$path"] = dict(node["$path"], optional="../" + node["$path"]["optional"])
        for key, value in list(node.items()):
            if not key.startswith("$") and isinstance(value, dict):
                node[key] = rebase(value)
        if "$className" not in node and "$path" not in node:
            node["$className"] = "Folder" # a container such as StarterPlayerScripts; the task merges it into the real one
        return node

    tree = {"$className": "Folder"}
    for service, node in project["tree"].items():
        if service.startswith("$"):
            continue
        folder = {key: value for key, value in rebase(node).items() if key == "$path" or not key.startswith("$")}
        if "$path" not in folder:
            folder["$className"] = "Folder"
        tree[service] = folder
    return {"name": "SyferCloudTests", "tree": tree}


def build_model():
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    (build / "cloud-tests.project.json").write_text(json.dumps(model_project(), indent=2), encoding="utf-8")
    home = Path(os.environ.get("SYFER_HOME") or Path.home()) if os.name != "nt" else Path.home()
    exe = home / ".rokit" / "bin" / ("rojo.exe" if os.name == "nt" else "rojo")
    output = build / "cloud-tests.rbxm"
    subprocess.run([str(exe), "build", str(build / "cloud-tests.project.json"), "--output", str(output)], check=True)
    return output


class Client:
    def __init__(self):
        self.key = os.environ.get("ROBLOX_LUAU_API_KEY", "").strip()

    def call(self, method, url, body=None, raw=None, content_type="application/json"):
        headers = {"User-Agent": "syfer-luau-cloud"}
        if self.key and url.startswith("https://apis.roblox.com/"):
            headers["x-api-key"] = self.key
        data = raw if raw is not None else (json.dumps(body).encode("utf-8") if body is not None else None)
        if data is not None:
            headers["Content-Type"] = content_type
        for attempt in range(6):
            request = urllib.request.Request(url, data=data, method=method, headers=headers)
            try:
                with urllib.request.urlopen(request, timeout=120) as response:
                    text = response.read().decode("utf-8") or "{}"
                    return json.loads(text) if text.lstrip().startswith(("{", "[")) else {}
            except urllib.error.HTTPError as error:
                detail = error.read().decode("utf-8", "replace")[:500]
                if error.code in (401, 403):
                    sys.exit(f"Roblox refused the key ({error.code}) for {method} {url.split('?')[0]}: {detail}\n"
                             "Stop here and report it to the owner (factory/CLOUD.md); do not work around it.")
                if error.code == 429 or error.code >= 500:
                    time.sleep(2 ** attempt)
                    continue
                sys.exit(f"{method} {url.split('?')[0]} failed ({error.code}): {detail}")
            except urllib.error.URLError as error:
                # Only the host: the upload URL is signed. A proxy that refuses the host answers CONNECT with 403.
                host = urllib.parse.urlsplit(url).hostname
                sys.exit(f"Could not reach {host} ({error.reason}). A cloud environment with a domain allowlist must "
                         f"allow it (factory/CLOUD.md in the Factory, \"Studio-only checks\").")
        sys.exit(f"{method} {url.split('?')[0]} kept failing; try again later.")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--universe", required=True, type=int)
    parser.add_argument("--place", required=True, type=int)
    parser.add_argument("--version", type=int, help="place version (default: the latest)")
    parser.add_argument("--only", help="comma-separated spec names (default: every studio-only spec)")
    parser.add_argument("--timeout", type=int, default=300, help="seconds, at most 300")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    only = "nil"
    if args.only:
        only = "{ " + ", ".join(json.dumps(name.strip()) for name in args.only.split(",") if name.strip()) + " }"
    script = TASK.replace("__ONLY__", only)
    model = build_model()
    data = model.read_bytes()
    place = f"universes/{args.universe}/places/{args.place}" + (f"/versions/{args.version}" if args.version else "")
    print(f"Model {model.name}: {len(data) / 1e6:.1f} MB. Task against {place}, specs: {args.only or 'every studio-only spec'}.")
    if args.dry_run:
        print("Dry run: nothing was sent to Roblox.")
        return 0

    client = Client()
    upload = client.call("POST", API + f"universes/{args.universe}/luau-execution-session-task-binary-inputs",
                         {"size": len(data)})
    client.call("PUT", upload["uploadUri"], raw=data, content_type="application/octet-stream")
    task = client.call("POST", API + place + "/luau-execution-session-tasks",
                       {"script": script, "timeout": f"{min(args.timeout, 300)}s", "binaryInput": upload["path"]})
    deadline = time.time() + args.timeout + 120
    while task.get("state") not in ("COMPLETE", "FAILED", "CANCELLED"):
        if time.time() > deadline:
            sys.exit(f"The task {task.get('path')} did not finish in time.")
        time.sleep(3)
        task = client.call("GET", API + task["path"])
    logs = client.call("GET", API + task["path"] + "/logs?maxPageSize=10000")
    for page in logs.get("luauExecutionSessionTaskLogs", []):
        for line in page.get("messages", []):
            print(line)
    if task["state"] != "COMPLETE":
        error = task.get("error") or {}
        print(f"Task {task['state']}: {error.get('code', '')} {error.get('message', '')}".rstrip())
        return 1
    results = (task.get("output") or {}).get("results") or []
    print(results[0] if results else "(no summary returned)")
    return 1 if len(results) > 1 and results[1] else 0


if __name__ == "__main__":
    sys.exit(main())
