"""Route the pinned OHOS Flutter embedding's keyboard Paste to the app's PasteButton."""

from pathlib import Path
import sys

START = "  static getPasteDataAsync(): Promise<string> {"
END = "  static async getTargetTypesData("
HANDLER = """  static getPasteDataAsync(): Promise<string> {
    const context = FlutterManager.getInstance().getUIAbility().context;
    return new Promise<string>((resolve) => {
      // An ability being torn down may have already detached the listener.
      const timeout = setTimeout(() => resolve(''), 60000);
      context.eventHub.emit('mithka.keyboardPaste', (text: string) => {
        clearTimeout(timeout);
        resolve(text);
      });
    });
  }

"""


def patch(path):
    source = path.read_text(encoding="utf-8")
    if HANDLER in source:
        return
    if source.count(START) != 1 or source.count(END) != 1:
        raise SystemExit("Unexpected PasteboardUtils API, check the pinned OHOS Flutter fork")
    start, end = source.index(START), source.index(END)
    original = source[start:end]
    if "ohos.permission.READ_PASTEBOARD" not in original or original.count("static ") != 1:
        raise SystemExit("Unexpected getPasteDataAsync implementation, review the OHOS clipboard patch")
    patched = source[:start] + HANDLER + source[end:]
    patched = patched.replace('import { abilityAccessCtrl } from "@kit.AbilityKit";\n', '')
    patched = patched.replace("Requests READ_PASTEBOARD permission if needed.", "Requests a user-confirmed paste.")
    path.write_text(patched, encoding="utf-8")


if __name__ == "__main__":
    patch(Path(sys.argv[1]))
