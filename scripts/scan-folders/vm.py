"""The VM lane uses VMPal input and OCR. It needs no guest Accessibility grant."""

import json
import re
import subprocess
import time

VMPAL = "/Applications/VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine"
VERSION = "891.2.3"


def wait_for(description, check, timeout=30):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        result = check()
        if result:
            return result
        time.sleep(0.4)
    raise RuntimeError("VM timed out waiting for " + description)


class Guest:
    def __init__(self, name, menu_x):
        self.name = name
        self.menu_x = menu_x
        self.vp = [VMPAL, "--cli"]
        self.exec = self.vp + ["exec", name, "--", "/bin/bash", "-euo", "pipefail", "-c"]
        self.ui = self.vp + ["ui", name]
        self.process = None

    def shell(self, script):
        return subprocess.check_output(self.exec + [script], text=True, timeout=120).strip()

    def act(self, *actions):
        def action(item):
            if isinstance(item, tuple):
                return {"action": "left_click", "coordinate": item}
            if isinstance(item, float):
                return {"action": "wait", "duration": item}
            if isinstance(item, str):
                return {"action": "key", "text": item}
            return item

        subprocess.run(self.ui + ["act", json.dumps([action(a) for a in actions]), "--observe", "none"],
                       check=True, capture_output=True, timeout=45)

    def words(self):
        screen = json.loads(subprocess.check_output(self.ui + ["observe", "--text", "--json"], timeout=15))
        if screen["screen"]["width"] != 1280:
            raise RuntimeError("Expected VMPal's default 1280-wide coordinate space")
        return screen["text"]

    def find(self, pattern):
        def locate():
            matches = [(w["x"], w["y"]) for w in self.words() if re.fullmatch(pattern, w["text"])]
            return matches[0] if len(matches) == 1 else None
        return wait_for(pattern, locate)

    def windows(self):
        # A second DuoUpdater may already be running. Use only our child's
        # windows and verify the popover belongs to it before opening Workbench.
        info = self.shell(f"""cd {self.root}
p=$(cat pid)
test "$(ps -p "$p" -o comm=)" = "{self.executable}"
osascript -l JavaScript -e "
ObjC.import('AppKit'); ObjC.import('CoreGraphics')
const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0)))
JSON.stringify([$.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == $p,
                $.NSScreen.mainScreen.frame.size.width, list.filter(w => w.kCGWindowOwnerPID == $p)])
" """)
        return json.loads(info)

    def active(self):
        if not self.windows()[0]:
            raise RuntimeError("The VM test app lost focus")

    def workbench(self):
        self.act((self.menu_x, 10), 0.3)
        active, width, windows = self.windows()
        popover = [w["kCGWindowBounds"] for w in windows if w["kCGWindowLayer"] == 101]
        if not active or len(popover) != 1:
            raise RuntimeError("Menu click did not open the test app")
        box = popover[0]
        scale = 1280 / width
        self.find(r"Show all.*")
        # The window icon immediately to the left of Quit has no text.
        icon = (round((box["X"] + box["Width"] - 42) * scale),
                round((box["Y"] + box["Height"] - 15) * scale))
        self.active()
        self.act(icon, 0.5)
        self.find(r"CLI( \d+)?")

    def start(self):
        self.process = subprocess.Popen(self.exec + [self.env + f"""
echo $$ > pid
exec {self.executable} -AppleLanguages '(en)' -ApplePersistenceIgnoreState YES \
-CheckFrequency manual -AutomaticUpdates NO -SUEnableAutomaticChecks NO \
-SUAutomaticallyUpdate NO -hasCompletedOnboarding YES > /dev/null 2>&1
"""], stdout=subprocess.DEVNULL)
        wait_for("the signed app", lambda: self.shell(
            f"cd {self.root}; test -s pid && ps -p $(cat pid) -o comm= || true") == self.executable)
        time.sleep(2)
        self.workbench()
        cli = self.find(r"CLI( \d+)?")
        self.active()
        self.act(cli, 0.4)
        self.search_box = self.find(r".*Search apps.*")
        self.search("Trial/Control", "Control")

    def stop(self):
        if self.process and self.process.poll() is None:
            self.shell(f"""cd {self.root}
p=$(cat pid)
test "$(ps -p "$p" -o comm=)" = "{self.executable}"
osascript -l JavaScript -e "ObjC.import('AppKit'); $.NSRunningApplication.runningApplicationWithProcessIdentifier($p).terminate"
""")
            self.process.wait(timeout=20)
        self.process = None

    def result(self, query, folder):
        def correct():
            words = [w["text"] for w in self.words()]
            if not any(query in word for word in words):
                return False
            if not folder:
                return any(word.startswith("No Results") and query in word for word in words)
            return ("Leaf" in words and VERSION in words
                    and any(word.endswith(folder + "/leaf") for word in words))
        wait_for("Workbench " + query, correct, 60)

    def search(self, query, folder=None):
        self.active()
        self.act(self.search_box, "cmd+a", {"action": "type", "text": query}, 0.4)
        self.result(query, folder)

    def settings(self):
        self.active()
        self.act("cmd+,", 0.5)
        folders = self.find("Folders")
        self.active()
        self.act(folders, 0.4)
        self.find("Folders to scan")

    def cli(self, added):
        output = self.shell(self.env + "./duo list --json")
        rows = [json.loads(line) for line in output.splitlines()]
        inventory = [(r["path"], r.get("tool"), r.get("installedVersion")) for r in rows
                     if r.get("path", "").startswith(self.root + "/Trial/")]
        expected = [(self.root + "/Trial/Control/leaf", "leaf", VERSION)]
        if added:
            expected.append((self.folder + "/leaf", "leaf", VERSION))
        if sorted(inventory) != expected:
            raise RuntimeError("VM CLI returned the wrong set of paths or versions")

    def exercise(self):
        self.cli(False)
        self.start()
        self.search("Trial/My Tools")
        self.settings()
        self.act(self.find(r".*Add Folder.*"), 0.5)
        self.find(r"Choose a folder containing apps or command-line tools.")
        self.active()
        self.act("cmd+shift+g", 0.4, {"action": "type", "text": self.folder}, 0.5, "Return", 0.7)
        self.find(r".{0,3}My Tools")
        self.active()
        self.act(self.find("Add"), 1.0)
        screen = {w["text"] for w in self.words()}
        stuck = {"Add", "Cancel", "Choose a folder containing apps or command-line tools."} <= screen
        if stuck:
            # Diagnose the second failure in #2460 even when direct folder
            # selection failed. The fallback can never make this run pass.
            print("FAIL VM Add left the folder picker open", flush=True)
            self.active()
            self.act("cmd+shift+g", 0.4, {"action": "type", "text": self.folder + "/Choice.app"},
                     0.5, "Return", 0.6)
            self.active()
            self.act(self.find("Add"), 0.4)
        self.find(re.escape(self.folder))
        self.cli(True)
        self.active()
        self.act("cmd+w", 0.4)
        if stuck:
            self.search("Trial/Control", "Control")
            self.search("Trial/My Tools", "My Tools")
            raise RuntimeError("VM accepted the app but not its enclosing folder")
        self.result("Trial/My Tools", "My Tools")
        self.search("Tools/Nested")
        self.search("My Tools/luvus")
        self.search("Trial/My Tools", "My Tools")
        self.act("cmd+w", 0.4)
        if any(w["kCGWindowLayer"] == 0 for w in self.windows()[2]):
            raise RuntimeError("VM Workbench did not close")
        self.workbench()
        self.result("Trial/My Tools", "My Tools")
        print("PASS VM selection, CLI, Workbench, exclusions and reopen", flush=True)
        self.stop()
        self.start()
        self.search("Trial/My Tools", "My Tools")
        self.settings()
        self.find(re.escape(self.folder))
        self.active()
        self.act(self.find("Remove"), 0.4)
        self.find("No extra folders yet.")
        self.cli(False)
        self.active()
        self.act("cmd+w", 0.4)
        self.result("Trial/My Tools", None)
        self.search("Trial/Control", "Control")
        self.shell(f'test -x "{self.folder}/leaf"')
        print("PASS VM relaunch and removal with control and fixture intact", flush=True)

    def run(self, release, app_hash, cli_hash):
        self.shell("""test "$(sysctl -n kern.hv_vmm_present)" = 1
if defaults read com.duoupdater.app CustomScanPaths >/dev/null 2>&1; then
    echo 'Use a test VM with no custom scan paths' >&2
    exit 1
fi""")
        self.root = self.shell("mktemp -d /tmp/DuoScan.XXXXXXXX")
        if not re.fullmatch(r"/tmp/DuoScan\.[A-Za-z0-9]{8}", self.root):
            raise RuntimeError("Invalid VM scratch directory")
        self.folder = self.root + "/Trial/My Tools"
        self.env = f"""cd {self.root}
export LEAF_INSTALL_DIR="$PWD/Trial/Control" DUO_STATE_DIR="$PWD/State"
"""
        self.executable = "/private" + self.root + "/DuoUpdater.app/Contents/MacOS/DuoUpdater"
        try:
            archive = release.parent / "pair.zip"
            subprocess.run(["ditto", "-c", "-k", release, archive], check=True)
            subprocess.run(self.vp + ["cp", archive, f"{self.name}:{self.root}/pair.zip"], check=True)
            self.shell(self.env + f"""
ditto -x -k pair.zip .
printf '%s\\n' '{app_hash}  DuoUpdater.app/Contents/MacOS/DuoUpdater' '{cli_hash}  duo' | shasum -a 256 -c -
codesign --verify --deep --strict DuoUpdater.app
codesign --verify --strict duo
mkdir -p 'Trial/My Tools/Nested' 'Trial/My Tools/Choice.app' Trial/Control
printf 'leaf {VERSION}\\n' > Trial/Control/leaf
cp Trial/Control/leaf 'Trial/My Tools/leaf'
cp Trial/Control/leaf 'Trial/My Tools/Nested/leaf'
printf 'unrelated\\n' > 'Trial/My Tools/luvus'
chmod 755 Trial/Control/leaf 'Trial/My Tools/'{{leaf,luvus,Nested/leaf}}
""")
            self.exercise()
        finally:
            self.stop()
            self.shell(f"""
paths=$(defaults read com.duoupdater.app CustomScanPaths 2>/dev/null || true)
if [[ "$paths" = "$(/usr/bin/printf '(\\n    \\"{self.folder}\\"\\n)')" || "$paths" = "$(/usr/bin/printf '(\\n)')" ]]; then
    defaults delete com.duoupdater.app CustomScanPaths
fi
rm -R -- {self.root}
! defaults read com.duoupdater.app CustomScanPaths >/dev/null 2>&1
""")
