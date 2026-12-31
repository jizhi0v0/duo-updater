# A second valid Developer ID is required for the team-mismatch controls.
# Keep the vendor code sealed. Never sign it, run it or publish it. A later
# website release requires a refreshed fixture or the verified archived ZIP.
vendor="$resources/PublisherOuter.zip"
if [[ -n "${DUO_BAIDU_FIXTURE_ZIP:-}" ]]; then
    cp -X "$DUO_BAIDU_FIXTURE_ZIP" "$vendor"
else
    curl --fail --silent --show-error --location --proto '=https' --max-time 180 \
        -o "$vendor" 'https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip'
fi
test "$(shasum -a 256 "$vendor" | cut -d ' ' -f1)" = ff488beed41feb2132b2a7983c3751d5003a6b1fb4ebf52e17412bf28fb1ca22
ditto -x -k "$vendor" "$root/vendor"
outer="$root/vendor/BaiduIMInstaller.app"
inner="$outer/Contents/Resources/BaiduIM.app"
for item in "$outer" "$inner"; do
    codesign --verify --strict --deep --all-architectures -R '=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "738UU3Y57V"' "$item"
done
test "$DUO_TEAM_ID" != 738UU3Y57V
test "$(plutil -extract CFBundleIdentifier raw "$outer/Contents/Info.plist")" = com.baidu.baiduiminstaller
test "$(plutil -extract CFBundleIdentifier raw "$inner/Contents/Info.plist")" = com.baidu.inputmethod.BaiduIM
test "$(plutil -extract CFBundleShortVersionString raw "$inner/Contents/Info.plist")" = 6.2
test "$(plutil -extract CFBundleVersion raw "$inner/Contents/Info.plist")" = 6.2.1.9
envelope PublisherInner vendor/BaiduIMInstaller.app/Contents/Resources/BaiduIM "$installer"
codesign --verify --strict --deep "$root/PublisherInner-stub.app/Contents/Resources/BaiduIM.app"
