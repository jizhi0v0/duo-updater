# Baidu registered installation

The signed probe first exercises publisher mismatches and a private privileged
exchange. Its separate Release helper is built from a fresh Core and CLI copy.
Both lanes verify the pinned official ZIP against the old vendor application.
Only the virtual machine installs it. The helper uses the production system
path, signatures, process checks and root writer, with an isolated home.
It supplies the pinned archive and offer instead of contacting the rolling
endpoint. It reads both staged identities before the actual commit.

Use a disposable Apple Silicon macOS guest with a verified return snapshot.
Prepare the genuine root-owned 6.0.3.66 Baidu input method at the system path.
Use another input source, stop Baidu and its service, and verify the installed
copy and user session before opting in. The privileged fixture and the real
exchange each need macOS approval. Never enable the registered run on a
personal installation. In the test guest, arm this specific copy once.

```sh
set -euC
umask 077
app='/Library/Input Methods/BaiduIM.app'
test "$(sysctl -n kern.hv_vmm_present)" = 1
printf '%s:%s' "$(stat -f %i "$app")" "$(stat -f %i "$app/Contents")" > /private/tmp/duo-baidu-registered-fixture
```

A missing marker, unexpected guest path, different baseline or failed
authorization fails the guest case. The helper consumes the marker before
the write. Restore the return snapshot after the run even on failure and
verify the restored state before releasing the VM.
