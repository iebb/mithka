"""Keep strict analysis while the HarmonyOS Flutter fork needs older imports."""
import subprocess
import sys

# Flutter 3.50 deprecated the two framework barrels and localization delegates.
# Their standalone replacements are not shared by the HarmonyOS SDK. Keep all
# other diagnostics fatal, including deprecations of individual widget APIs.
COMPAT = (
    "'package:flutter/material.dart' is deprecated",
    "'package:flutter/cupertino.dart' is deprecated",
    "'GlobalMaterialLocalizations' is deprecated",
    "'GlobalCupertinoLocalizations' is deprecated",
)


def main():
    result = subprocess.run(
        ["dart", "analyze", "--format=machine"], stdout=subprocess.PIPE, text=True
    )
    ignored = 0
    failed = False
    for line in result.stdout.splitlines():
        fields = line.split("|", 7)
        if (len(fields) == 8 and fields[0] == "INFO"
                and fields[2] == "DEPRECATED_MEMBER_USE"
                and fields[7].startswith(COMPAT)):
            ignored += 1
            continue
        print(line)
        failed = True
    print(f"Flutter SDK compatibility notices: {ignored}")
    return result.returncode or int(failed)


if __name__ == "__main__":
    sys.exit(main())
