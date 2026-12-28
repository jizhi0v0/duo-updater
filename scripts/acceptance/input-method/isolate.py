"""Bind the exported Core to the private copy, signer and local archive."""

from pathlib import Path
import sys

install = Path(sys.argv[1]).resolve()
if not install.parents[3].name.startswith(".input-method."):
    raise ValueError("Expected a private acceptance export")


def replace(file, old, new):
    path = install / file
    source = path.read_text()
    if source.count(old) != 1:
        raise ValueError("Expected a single isolation point in " + file)
    path.write_text(source.replace(old, new))


# Keep the installed copy, staged payload, second copy and every filesystem
# operation under the private home. Only the system-location comparison sees
# the equivalent logical path. Verify the real seals on the inert apps.
# Keep the one-click gate's real symlink and location checks. Bind the
# expected system installation to the same private copy as the handoff.
replace("../Recipes/com-qianwen-inputmethod-desktopime.swift",
        '.installedAt(path: "/Library/Input Methods/QianwenIME.app")',
        '.installedAt(path: QianwenAcceptance.target.path)')
policy = "InputMethodHandoff.swift"
replace(policy, 'return path.path == location && NestedAppGuard.resolvedPath(location) == location',
        '''let candidate = path.path == QianwenAcceptance.target.path ? "/Library/Input Methods/QianwenIME.app" : path.path
        return candidate == location && NestedAppGuard.resolvedPath(location) == location''')
for value in ["app.path", "root"]:
    replace(policy, f"SignatureVerifier.infoPlist(of: {value})", f"QianwenAcceptance.info(of: {value})")
replace(policy, "SignatureVerifier.teamIdentifier(at: app.path)", "QianwenAcceptance.team(at: app.path)")
vendor = "VendorInstaller.swift"
replace(vendor, "InputMethodHandoff.checkPayload(SignatureVerifier.infoPlist(of: newApp)",
        "InputMethodHandoff.checkPayload(QianwenAcceptance.info(of: newApp)")
replace(vendor, "        // Bytes this app's OWN updater has already fetched for exactly this release.",
        """        if result.app.path.path == QianwenAcceptance.target.path {
            return try QianwenAcceptance.download(downloadURL)
        }
        // Bytes this app's OWN updater has already fetched for exactly this release.""")

# A stopped copy must never receive a quit or launch. Record any attempt
# before the OS call, even if a later error would otherwise mask it.
transition = "InputMethodTransition.swift"
for path in ["result.app.path", "app.path"]:
    replace(transition, f"verifyCodeSignatureCapturingCdhash(appAt: {path})",
            f"verifyCodeSignatureCapturingCdhash(appAt: QianwenAcceptance.transitionSignatureRead({path}))")
replace(transition, "original.terminate()", "QianwenAcceptance.refuseProcessAction()")
replace(transition, "await AppRestarter.launchApp(app.path, activates: false)",
        "QianwenAcceptance.refuseProcessAction()")
replace(transition, "AppRestarter.runningInstances(of: app)", "QianwenAcceptance.instances()")
replace(transition, "NestedAppGuard.liveProcesses(includeUninspectable: true)", "QianwenAcceptance.snapshot()")
replace("InstallCoordinator.swift", "NestedAppGuard.liveProcesses(includeUninspectable: handoff || stoppedOnly)",
        "QianwenAcceptance.snapshot()")
replace("AutomaticInstall.swift", "NestedAppGuard.liveProcesses(includeUninspectable: true, diagnostic: capture)",
        "QianwenAcceptance.snapshot()")
