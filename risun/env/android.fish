set -l android_sdk "$HOME/.local/share/android-sdk"
if test -d "$android_sdk"
    set -gx ANDROID_HOME "$android_sdk"
    set -gx ANDROID_SDK_ROOT "$android_sdk"
end

set -l ndk_builds "$android_sdk/ndk"/*/ndk-build
if set -q ndk_builds[1]
    set -gx NDK (path dirname $ndk_builds | sort -V)[-1]
end
