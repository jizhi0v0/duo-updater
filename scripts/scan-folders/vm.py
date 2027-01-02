"""The VM lane uses VMPal input and OCR. It needs no guest Accessibility grant."""

import json
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time

VMPAL = "/Applications/VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine"


class ObservationTimeout(RuntimeError):
    pass


def wait_for(description, check, timeout=30, interval=0.4):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        result = check()
        if result:
            return result
        time.sleep(interval)
    raise ObservationTimeout("Timed out waiting for " + description)


class Guest:
    def __init__(self, name, menu_x):
        self.name = name
        self.menu_x = menu_x
        self.vp = [VMPAL, "--cli"]
        self.exec = self.vp + ["exec", name, "--", "/bin/bash", "-euo", "pipefail", "-c"]
        self.ui = self.vp + ["ui", name]
        self.process = None

    def shell(self, script):
        # One execution slot is occupied by the test app. Retry only a
        # VMPal refusal before launch, never an executed guest command.
        for attempt in range(16):
            try:
                return subprocess.check_output(self.exec + [script], text=True, timeout=120,
                                               start_new_session=True, stderr=subprocess.PIPE).strip()
            except subprocess.CalledProcessError as error:
                if (attempt == 15 or error.returncode != 125 or not error.stderr.startswith(
                        "vmpal: Two CLI commands are already running in this VM.")):
                    raise
                time.sleep(1)

    def refresh_events(self, before=""):
        script = Path(__file__).with_name("refresh.sh").read_text()
        events = self.shell(f'cd {self.root}\nset -- "$(cat pid)" "{before}"\n' + script)
        if not re.fullmatch(r"[0-9]{17}:W[WS]*SA?", events):
            raise RuntimeError("Unexpected VM refresh events")
        return events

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
                       check=True, stdout=subprocess.DEVNULL, timeout=45, start_new_session=True)

    def words(self):
        screen = json.loads(subprocess.check_output(self.ui + ["observe", "--text", "--json"],
                                                    timeout=15, start_new_session=True))
        if screen["screen"]["width"] != 1280:
            raise RuntimeError("Expected VMPal's default 1280-wide coordinate space")
        # In the three-tab layout the CLI and Restore badges fit on one
        # line and Vision can merge them. Keep only the CLI's own count.
        words = []
        for word in screen["text"]:
            tabs = re.fullmatch(r"(CLI \d+) Restore(?: \d+| [oO])?", word["text"])
            if tabs:
                words.append(dict(word, text=tabs[1], x=round(word["x"] - word["width"] * 0.39)))
                words.append(dict(word, text="Restore", x=round(word["x"] + word["width"] * 0.24)))
            else:
                words.append(word)
        return words

    def find(self, pattern, window=None):
        def locate():
            matches = [(w["x"], w["y"]) for w in self.visible(window) if re.fullmatch(pattern, w["text"])]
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
const size = $.NSScreen.mainScreen.frame.size
// Dock and Notification Center install non-sharing display-sized event
// surfaces above normal windows. Keep any actual panel or notification.
const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0))).filter(w => {{
    const b = w.kCGWindowBounds
    if (w.kCGWindowSharingState !== 0 || w.kCGWindowLayer <= 0 || b.X !== 0 || b.Y !== 0 ||
        b.Width !== size.width || b.Height !== size.height) return true
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(w.kCGWindowOwnerPID)
    return !['com.apple.dock', 'com.apple.notificationcenterui'].includes(ObjC.unwrap(app.bundleIdentifier))
}})
JSON.stringify([$.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == $p,
    size.width,
    list.map(w => ({{owned: w.kCGWindowOwnerPID == $p, id: w.kCGWindowNumber,
                   layer: w.kCGWindowLayer, box: w.kCGWindowBounds}}))])
" """)
        return json.loads(info)

    def active(self):
        if not self.windows()[0]:
            raise RuntimeError("The VM test app lost focus")

    def require_settings(self):
        active, _, windows = self.windows()
        normal = [w["id"] for w in windows if w["owned"] and w["layer"] == 0]
        if not active or normal != [self.settings_id, self.workbench_id]:
            raise RuntimeError("VM Settings lost focus during a live Workbench check")

    def workbench(self):
        self.act((self.menu_x, 10), 0.3)
        active, width, windows = self.windows()
        popover = [w for w in windows if w["owned"] and w["layer"] == 101]
        if not active or len(popover) != 1:
            raise RuntimeError("Menu click did not open the test app")
        box = popover[0]["box"]
        scale = 1280 / width
        self.find(r"Show all.*", popover[0]["id"])
        # The window icon immediately to the left of Quit has no text.
        icon = (round((box["X"] + box["Width"] - 42) * scale),
                round((box["Y"] + box["Height"] - 15) * scale))
        self.active()
        self.act(icon, 0.5)
        self.find(r"CLI( \d+)?")
        _, _, windows = self.windows()
        normal = [w for w in windows if w["owned"] and w["layer"] == 0]
        if len(normal) != 1:
            raise RuntimeError("Cannot identify the VM Workbench")
        self.workbench_id = normal[0]["id"]
        self.sidebar_right = self.find(r"Restore(?: \d+| [oO])?", self.workbench_id)[0] + 38
        self.cli_button = self.find(r"CLI( \d+)?", self.workbench_id)

    def start(self):
        self.process = subprocess.Popen(self.exec + [self.env + f"""
echo $$ > pid
exec {self.executable} -AppleLanguages '(en)' -ApplePersistenceIgnoreState YES \
-CheckFrequency manual -AutomaticUpdates NO -SUEnableAutomaticChecks NO \
-SUAutomaticallyUpdate NO -hasCompletedOnboarding YES > /dev/null 2>&1
"""], stdout=subprocess.DEVNULL, start_new_session=True)
        wait_for("the signed app", lambda: self.shell(
            f"cd {self.root}; test -s pid && ps -p $(cat pid) -o comm= || true") == self.executable)
        time.sleep(2)
        self.workbench()
        self.active()
        self.act(self.cli_button, 0.4)
        self.search_box = self.find(r".*Search tools.*", self.workbench_id)
        self.search("Trial/Control", "Control")

    def stop(self):
        if self.process is None:
            return
        client, self.process = self.process, None
        premature = client.poll() is not None
        guard = f"""cd {self.root}
test -s pid || exit 0
p=$(cat pid)
is_test_app() {{ test "$(ps -p "$p" -o comm=)" = "{self.executable}"; }}
is_test_app || exit 0
"""
        clean = False
        try:
            self.shell(guard + """osascript -l JavaScript -e "ObjC.import('AppKit'); $.NSRunningApplication.runningApplicationWithProcessIdentifier($p).terminate" """)
            if premature:
                raise RuntimeError("VM execution client exited before quit")
            if client.wait(timeout=20) != 0:
                raise RuntimeError("Unexpected VM app exit status")
            self.shell(guard + "exit 1")
            clean = True
        finally:
            if not clean:
                # A dead VMPal client does not establish that the guest quit.
                # Check only the exact test process before any forced cleanup.
                self.shell(guard + """
for i in {1..20}; do sleep 0.1; is_test_app || exit 0; done
is_test_app && kill -KILL "$p"
for i in {1..20}; do is_test_app || exit 0; sleep 0.1; done
exit 1
""")
                client.wait(timeout=10)

    def visible(self, window_id):
        words = self.words()
        active, width, windows = self.windows()
        if not active:
            raise RuntimeError("Lost focus while reading the test app")

        def visible(word):
            x, y = word["x"] * width / 1280, word["y"] * width / 1280
            # WindowServer returns front to back. Discard occluded text.
            for window in windows:
                box = window["box"]
                if (box["X"] <= x < box["X"] + box["Width"]
                        and box["Y"] <= y < box["Y"] + box["Height"]):
                    return window["owned"] and (window_id is None or window["id"] == window_id)
            return False

        return [w for w in words if visible(w)]

    def sidebar(self):
        return [w for w in self.visible(self.workbench_id) if w["x"] <= self.sidebar_right]

    def recognize(self, region, reader, *args):
        with tempfile.TemporaryDirectory() as scratch:
            image = scratch + "/region.png"
            subprocess.run(self.ui + ["screenshot", "-o", image, "--region", region, "--png"],
                           check=True, stdout=subprocess.DEVNULL, timeout=15, start_new_session=True)
            return subprocess.check_output(["osascript", "-l", "JavaScript", "-e", reader, image, *args],
                                           text=True, timeout=60, start_new_session=True).strip()

    def read_row(self, path, directory):
        # VMPal can misread the filename or omit the small version label.
        # Read both from one native-resolution crop and discard it immediately.
        # Reject a row that moved meanwhile.
        x, y = path["x"], path["y"]
        left = max(0, x - path["width"] // 2 - 12)
        region = f"{left},{y - 14},{self.sidebar_right},{y + 22}"
        result = self.recognize(region, """
ObjC.import("Vision")
function run([image, suffix, version]) {
    const reader = $.VNRecognizeTextRequest.alloc.init
    reader.usesLanguageCorrection = false
    const input = $.NSURL.fileURLWithPath($(image))
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(input, $({}))
    if (!handler.performRequestsError($([reader]), Ref())) throw Error("Could not read VM row")
    const rows = []
    for (let i = 0; i < reader.results.count; i++) {
        const item = reader.results.objectAtIndex(i)
        rows.push({text: ObjC.unwrap(item.topCandidates(1).firstObject.string), y: item.boundingBox.origin.y})
    }
    return rows.some(p => p.text.endsWith(suffix) && rows.some(v => v.text === version && v.y < p.y))
}
""", directory + "/leaf", self.version)
        return result == "true" and any(
            w["text"] == path["text"] and abs(w["x"] - x) <= 2 and abs(w["y"] - y) <= 5
            for w in self.sidebar())

    def read_badge(self, label, count):
        # On a stacked tab the small "1" above CLI often disappears from
        # full-screen OCR. Read the label and badge in a single native crop.
        # The neighbouring tabs and their counts must stay outside it.
        active, width, windows = self.windows()
        if not active:
            return False
        scale = 1280 / width
        x, y = label["x"], label["y"]
        rect = [round(edge) for edge in (x - 28 * scale, y - 26 * scale, x + 28 * scale, y + 10 * scale)]
        left, top, right, bottom = (edge / scale for edge in rect)
        for window in windows:
            box = window["box"]
            x1, y1 = box["X"], box["Y"]
            x2, y2 = x1 + box["Width"], y1 + box["Height"]
            if x1 >= right or y1 >= bottom or x2 <= left or y2 <= top:
                continue
            if (not window["owned"] or window["id"] != self.workbench_id
                    or not (x1 <= left and y1 <= top and x2 >= right and y2 >= bottom)):
                return False
            break
        else:
            return False
        result = self.recognize(",".join(map(str, rect)), """
ObjC.import("Vision")
ObjC.import("CoreGraphics")
function run([image]) {
    const input = $.NSURL.fileURLWithPath($(image))
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(input, $({}))
    function read(badge) {
        const reader = $.VNRecognizeTextRequest.alloc.init
        reader.usesLanguageCorrection = false
        if (badge) {
            // Fast recognition picks up isolated digits. Read above the
            // title, including the entire count slot beside the icon.
            reader.recognitionLevel = $.VNRequestTextRecognitionLevelFast
            reader.regionOfInterest = $.CGRectMake(0.38, 0.44, 0.61, 0.55)
        }
        if (!handler.performRequestsError($([reader]), Ref())) throw Error("Could not read VM tab")
        const rows = []
        for (let i = 0; i < reader.results.count; i++) {
            const item = reader.results.objectAtIndex(i)
            const box = item.boundingBox
            rows.push({text: ObjC.unwrap(item.topCandidates(1).firstObject.string),
                       x: box.origin.x + box.size.width / 2, y: box.origin.y + box.size.height / 2})
        }
        return rows
    }
    const rows = read(false)
    const labels = rows.filter(row => row.y < 0.44)
    const badges = read(true)
    if (labels.length !== 1 || labels[0].text !== 'CLI' || Math.abs(labels[0].x - 0.5) > 0.15 ||
        badges.length !== 1) return ''
    const numbers = rows.filter(row => row.y >= 0.44).map(row => row.text).join(' ').match(/[0-9]+/g)
    if (numbers && (numbers.length !== 1 || numbers[0] !== badges[0].text)) return ''
    return badges[0].text
}
""")
        return result == count

    def counted_sidebar(self, count):
        def tab(words):
            nearby = [w for w in words if abs(w["x"] - self.cli_button[0]) < 30
                      and abs(w["y"] - self.cli_button[1]) < 23]
            labels = [w for w in nearby if w["text"] == "CLI"]
            readings = [w["text"].removeprefix("CLI ") for w in nearby
                        if re.fullmatch(r"(?:CLI )?\d+", w["text"])]
            return labels, readings

        words = self.sidebar()
        labels, readings = tab(words)
        if readings:
            return words if readings == [count] and len(labels) <= 1 else []
        if len(labels) != 1 or not self.read_badge(labels[0], count):
            return []

        # A search can change while Vision reads the cropped badge. Keep
        # the count only if both snapshots show the same query and rows
        # at the same positions. A changed frame gets a fresh attempt.
        def frame(items):
            return sorted((w["text"], w["x"], w["y"]) for w in items)

        return words if frame(self.sidebar()) == frame(words) else []

    def result(self, query, folder, custom=None, *, behind_settings=False):
        def correct():
            if behind_settings:
                self.require_settings()
            # Check the number of copies even when OCR misses a path.
            words = self.counted_sidebar("2" if custom else "1") if folder else self.sidebar()
            # OCR may join the magnifying glass to the query as "Q ".
            # A narrower search can hide a stale row during live removal.
            if not any(w["text"] in (query, "Q " + query)
                       and abs(w["y"] - self.search_box[1]) < 8 for w in words):
                return False
            empty = any(w["text"] in (f'No Results for "{query}"', f'No Results for “{query}”')
                        for w in words)
            if not folder:
                return empty

            def row(directory):
                paths = [w for w in words if directory + "/" in w["text"]]
                if len(paths) != 1:
                    return False
                path = paths[0]
                versions = [w["text"] for w in words if 0 < w["y"] - path["y"] < 24
                            and re.fullmatch(r"\d+\.\d+\.\d+", w["text"])]
                if versions and versions != [self.version]:
                    return False
                if versions and path["text"].endswith(directory + "/leaf"):
                    return True
                return self.read_row(path, directory)

            if empty or not any(w["text"] == "Leaf" for w in words) or not row(folder):
                return False
            if custom:
                return row(self.custom_name)
            # A second visible copy contradicts a single-result badge,
            # even if the other row's path was truncated.
            other = self.custom_name if folder == "Control" else "Control"
            return (sum(w["text"] == "Leaf" for w in words) == 1
                    and not any(other + "/" in w["text"] for w in words))
        wait_for("Workbench " + query, correct, 60)
        if behind_settings:
            self.require_settings()

    def search(self, query, folder=None, custom=None):
        self.active()
        self.act(self.search_box, "cmd+a", {"action": "type", "text": query}, 0.4)
        self.result(query, folder, custom)

    def settings(self):
        self.active()
        self.act("cmd+,", 0.5)
        _, _, windows = self.windows()
        ids = [w["id"] for w in windows if w["owned"] and w["layer"] == 0 and w["id"] != self.workbench_id]
        if len(ids) != 1:
            raise RuntimeError("Cannot identify the VM Settings window")
        self.settings_id = ids[0]
        folders = self.find("Folders", self.settings_id)
        self.active()
        self.act(folders, 0.4)
        self.find("Folders to scan", self.settings_id)
        # Keep the query and result visible while Settings is still in
        # front. Closing Settings would trigger a separate focus refresh.
        active, width, windows = self.windows()
        others = [w["box"] for w in windows if w["owned"] and w["id"] == self.settings_id]
        if not active or len(others) != 1:
            raise RuntimeError("Cannot place Settings next to Workbench")
        box = others[0]
        scale = 1280 / width
        shift = round(self.sidebar_right + 12 - box["X"] * scale)
        if shift > 0:
            x = round((box["X"] + box["Width"] - 90) * scale)
            y = round((box["Y"] + 17) * scale)
            self.act({"action": "left_click_drag", "start_coordinate": [x, y],
                      "coordinate": [x + shift, y], "durationMs": 400}, 0.4)

    def cli(self, added):
        output = self.shell(self.env + "./duo list --json")
        rows = [json.loads(line) for line in output.splitlines()]
        inventory = []
        for row in rows:
            path = row.get("path", "").removeprefix("/private")
            if path.startswith(self.root + "/Trial/"):
                inventory.append((path, row.get("tool"), row.get("installedVersion")))
        expected = [(self.root + "/Trial/Control/leaf", "leaf", self.version)]
        if added:
            expected.append((self.folder + "/leaf", "leaf", self.version))
        if sorted(inventory) != expected:
            raise RuntimeError("VM CLI returned the wrong set of paths or versions")

    def remove_fixture(self):
        if self.paths() != [self.folder]:
            raise RuntimeError("VM scan folders changed before removal")
        # Match the full path and its own button in the same frame. A
        # Remove button from another row must never be a fallback.
        words = self.visible(self.settings_id)
        labels = [w for w in words if w["text"] == self.folder]
        buttons = [w for w in words if w["text"] == "Remove"]
        if (len(labels) != 1 or len(buttons) != 1 or buttons[0]["x"] <= labels[0]["x"]
                or abs(buttons[0]["y"] - labels[0]["y"]) > 12):
            raise RuntimeError("Cannot identify the VM fixture's Remove button")
        self.require_settings()
        self.act((buttons[0]["x"], buttons[0]["y"]), 0.4)

    def confirm_picker(self):
        # A common folder name can also be a visible sibling, or a stale
        # location if Go to Folder failed. Check this run's unique name
        # in the location popup and the Add button in the same frame.
        def selection():
            words = self.visible(None)
            headings = [w for w in words if w["text"] == "Choose a folder containing apps or command-line tools."]
            buttons = [w for w in words if w["text"] == "Add"]
            if len(headings) != 1 or len(buttons) != 1:
                return None
            top, button = headings[0]["y"], buttons[0]
            if any(re.fullmatch(r".{0,3}" + re.escape(self.custom_name), w["text"])
                   and top < w["y"] < top + (button["y"] - top) * 0.18 for w in words):
                return button["x"], button["y"]

        button = wait_for("the selected VM fixture in the folder picker", selection)
        self.active()
        self.act(button, 1.0)

    def exercise(self, negative_control):
        observed = []
        # Keep empty-state searches short enough to fit in the sidebar.
        # The run-specific directory distinguishes them from other tools.
        query = self.custom_name
        self.cli(False)
        self.start()
        self.search(query)
        observed.append("initial-absence")
        before_add = self.refresh_events()
        self.settings()
        self.act(self.find(r".*Add Folder.*", self.settings_id), 0.5)
        self.find(r"Choose a folder containing apps or command-line tools.")
        self.active()
        self.act("cmd+shift+g", 0.4, {"action": "type", "text": self.folder}, 0.5, "Return", 0.7)
        self.confirm_picker()
        screen = {w["text"] for w in self.visible(None)}
        stuck = {"Add", "Cancel", "Choose a folder containing apps or command-line tools."} <= screen
        if stuck:
            # Diagnose the second failure in #2460 even when direct folder
            # selection failed. The fallback can never make this run pass.
            print("FAIL VM Add left the folder picker open", flush=True)
            self.shell(f'mkdir "{self.folder}/Choice.app"')
            self.active()
            self.act("cmd+shift+g", 0.4, {"action": "type", "text": self.folder + "/Choice.app"},
                     0.5, "Return", 0.6)
            self.confirm_picker()
        self.find(re.escape(self.folder), self.settings_id)
        self.require_settings()
        if stuck:
            self.cli(True)
            try:
                self.result(query, self.custom_name, behind_settings=True)
            except ObservationTimeout:
                if any(w["text"].startswith("No Results") and query in w["text"]
                       for w in self.sidebar()):
                    raise RuntimeError("VM Add failed and Workbench missed the CLI-confirmed copy")
                raise
            raise RuntimeError("VM accepted the app but not its enclosing folder")
        if self.paths() != [self.folder]:
            raise RuntimeError("VM Settings did not save the chosen directory")
        observed.append("add-folder")
        # Omit different assertions than the physical Mac in the drill.
        if not negative_control:
            self.cli(True)
            observed.append("cli-discovery")
        self.result(query, self.custom_name, behind_settings=True)
        self.refresh_events(before_add)
        self.require_settings()
        observed.append("live-discovery")
        self.active()
        self.act("cmd+w", 0.4)
        self.search(self.folder_id + "/Nested")
        observed.append("exclude-nested")
        if not negative_control:
            self.search(self.folder_id + "/luvus")
            observed.append("exclude-unrelated")
        self.search(query, self.custom_name)
        self.act("cmd+w", 0.4)
        if any(w["owned"] and w["layer"] == 0 for w in self.windows()[2]):
            raise RuntimeError("VM Workbench did not close")
        self.workbench()
        self.search_box = self.find(r"(?:Q )?" + re.escape(query), self.workbench_id)
        self.result(query, self.custom_name)
        observed.append("window-reopen")
        self.stop()
        self.start()
        self.search(query, self.custom_name)
        observed.append("process-relaunch")
        self.search("Trial/", "Control", custom=True)
        before_remove = self.refresh_events()
        self.settings()
        self.find(re.escape(self.folder), self.settings_id)
        self.remove_fixture()
        self.find("No extra folders yet.", self.settings_id)
        self.require_settings()
        self.cli(False)
        observed.append("cli-removal")
        self.result("Trial/", "Control", custom=False, behind_settings=True)
        self.refresh_events(before_remove)
        self.require_settings()
        self.active()
        self.act("cmd+w", 0.4)
        self.search("Trial/Control", "Control")
        self.search(query)
        observed.append("live-removal")
        self.stop()
        self.shell(f'test -x "{self.folder}/leaf" && printf "leaf {self.version}\\n" | cmp - "{self.folder}/leaf"')
        observed.append("file-preserved")
        if self.paths() != []:
            raise RuntimeError("VM folder returned at quit")
        self.cli(False)
        return observed

    def paths(self):
        return json.loads(self.shell("""osascript -l JavaScript <<'JS'
ObjC.import('Foundation')
const prefs = $.NSUserDefaults.alloc.initWithSuiteName('com.duoupdater.app')
const paths = ObjC.deepUnwrap(prefs.objectForKey('CustomScanPaths'))
JSON.stringify(paths === undefined ? null : paths)
JS"""))

    def cleanup(self):
        # Even a broken picker can save another directory in our scratch
        # tree. Preserve unrelated paths, including similar prefixes.
        self.shell(f"""
if test -s {self.root}/pid && test "$(ps -p "$(cat {self.root}/pid)" -o comm=)" = "{self.executable}"; then
    echo "Guest test app is still running. Preserving its files." >&2
    exit 1
fi
trap 'rm -R -- {self.root}' EXIT
osascript -l JavaScript <<'JS'
ObjC.import('Foundation')
const prefs = $.NSUserDefaults.alloc.initWithSuiteName('com.duoupdater.app')
const key = 'CustomScanPaths'
const current = ObjC.deepUnwrap(prefs.objectForKey(key))
if (current != null && !Array.isArray(current)) throw Error('Unexpected scan folder preference')
const paths = current || []
const roots = ['{self.root}', '/private{self.root}']
const remaining = paths.filter(path => !roots.some(root => path === root || path.startsWith(root + '/')))
if (!remaining.length && {str(self.prior is None).lower()}) prefs.removeObjectForKey(key)
else if (current == null || remaining.length !== paths.length) prefs.setObjectForKey($(remaining), key)
if (!prefs.synchronize) throw Error('Could not restore the scan folder preference')
JS
""")
        self.shell(f"test ! -e {self.root}")
        if self.paths() != self.prior:
            raise RuntimeError("VM scan folder preferences changed during the run")

    def run(self, release, app_hash, cli_hash, negative_control=False):
        self.shell('test "$(sysctl -n kern.hv_vmm_present)" = 1')
        self.prior = self.paths()
        if self.prior not in (None, []):
            raise RuntimeError("Use a test VM with no custom scan paths")
        # Establish a readable screen before launching or sending input.
        self.words()
        # Avoid narrow 1s and zeros next to punctuation in small labels.
        # Keep exact comparisons even if OCR drops a dot or a digit.
        self.root = "/tmp/DuoScan." + "".join(secrets.choice("23456789") for _ in range(8))
        # Keep the whole directory name visible after middle truncation.
        self.folder_id = "".join(secrets.choice("23456789") for _ in range(5))
        self.custom_name = "My " + self.folder_id
        self.folder = self.root + "/Trial/" + self.custom_name
        # The sidebar truncates the unique directory in the middle of
        # the path. A fresh version distinguishes this run's two copies.
        self.version = f"891.{''.join(secrets.choice('23456789') for _ in range(8))}.3"
        self.env = f"""cd {self.root}
export LEAF_INSTALL_DIR="$PWD/Trial/Control" DUO_STATE_DIR="$PWD/State"
"""
        self.executable = "/private" + self.root + "/DuoUpdater.app/Contents/MacOS/DuoUpdater"
        self.shell(f"mkdir -m 700 {self.root}")
        try:
            archive = release.parent / "pair.zip"
            subprocess.run(["ditto", "-c", "-k", release, archive], check=True, start_new_session=True)
            subprocess.run(self.vp + ["cp", archive, f"{self.name}:{self.root}/pair.zip"],
                           check=True, timeout=120, start_new_session=True)
            self.shell(self.env + f"""
ditto -x -k pair.zip .
printf '%s\\n' '{app_hash}  DuoUpdater.app/Contents/MacOS/DuoUpdater' '{cli_hash}  duo' | shasum -a 256 -c -
codesign --verify --deep --strict DuoUpdater.app
codesign --verify --strict duo
mkdir -p '{self.folder}/Nested' Trial/Control
printf 'leaf {self.version}\\n' > Trial/Control/leaf
cp Trial/Control/leaf '{self.folder}/leaf'
cp Trial/Control/leaf '{self.folder}/Nested/leaf'
printf 'unrelated\\n' > '{self.folder}/luvus'
chmod 755 Trial/Control/leaf '{self.folder}/'{{leaf,luvus,Nested/leaf}}
""")
            observed = self.exercise(negative_control)
        finally:
            try:
                self.stop()
            finally:
                self.cleanup()
        observed.append("restore-preferences")
        return observed
