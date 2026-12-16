import { MithkaPaste } from '../mithka/MithkaPaste'
import common from '@ohos.app.ability.common';
import { FlutterPage } from '@ohos/flutter_ohos'

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

@CustomDialog
struct PasteDialog {
  controller?: CustomDialogController
  onPaste: () => void = () => {}
  onCancel: () => void = () => {}

  build() {
    Row() {
      PasteButton()
        .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
          if (result === PasteButtonOnClickResult.SUCCESS) {
            this.onPaste()
          } else {
            this.onCancel()
            this.controller?.close()
          }
        })
    }.padding(16)
  }
}

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";

  private dialog: CustomDialogController = new CustomDialogController({
    builder: PasteDialog({
      onPaste: () => { this.paste.confirm() },
      onCancel: () => this.paste.cancel(),
    }),
    customStyle: true,
    autoCancel: true,
    cancel: () => this.paste.cancel(),
  })
  private paste: MithkaPaste = new MithkaPaste(
    (): void => { this.dialog.open() },
    (): void => { this.dialog.close() }
  )

  private onKeyboardPaste = (finish: (text: string) => void): void => {
    MithkaPaste.request(this.context, false).then((value) => {
      finish(typeof value === 'string' ? value : '')
    })
  }

  aboutToAppear(): void {
    this.paste.attach(this.context)
    this.context.eventHub.on('mithka.keyboardPaste', this.onKeyboardPaste)
  }

  onPageHide(): void {
    this.paste.cancel()
    this.dialog.close()
  }

  aboutToDisappear(): void {
    this.context.eventHub.off('mithka.keyboardPaste', this.onKeyboardPaste)
    this.paste.detach(this.context)
  }

  build() {
    Column() {
      FlutterPage({ viewId: this.viewId })
    }
  }

  onBackPress(): boolean {
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}
