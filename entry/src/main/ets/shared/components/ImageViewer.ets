import { deviceInfo } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { localized } from '../i18n/Localization';
import { ComponentMetrics as M } from '../model/ComponentMetrics';
import { ImageViewport, emptyImageViewport, imageDisplaySize, resizeImageViewport,
  zoomImageViewport, panImageViewport, fitImageViewport, IMAGE_MIN_ZOOM, IMAGE_MAX_ZOOM } from '../model/ImageViewport';
import { PageHeader } from './PageHeader';
import { IconButton } from './IconButton';
import { FormAction } from './FormAction';
import { FormFeedback } from './FormFeedback';

/** Older phones keep touch gestures without binding the API 17 mouse-wheel callback. */
class ImageAxisModifier implements AttributeModifier<StackAttribute> {
  private onAxis: (event: AxisEvent) => void;
  constructor(onAxis: (event: AxisEvent) => void) { this.onAxis = onAxis; }
  applyNormalAttribute(attributes: StackAttribute): void {
    if (deviceInfo.sdkApiVersion >= 17) attributes.onAxisEvent(this.onAxis);
  }
}

/** An in-window viewer. Its transforms never change App density, navigation, drafts, or SSH state. */
@Component
export struct ImageViewer {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('sourceChanged') source: string = '';
  @Prop name: string = '';
  @Prop busy: boolean = false;
  @Prop error: string = '';
  onClose: () => void = (): void => {};
  onRetry: () => void = (): void => {};
  @State private view: ImageViewport = emptyImageViewport();
  @State private decoding: boolean = true;
  @State private failed: boolean = false;
  private pinching: boolean = false;
  private panning: boolean = false;
  private gestureBase: ImageViewport = emptyImageViewport();
  private anchorX: number = 0;
  private anchorY: number = 0;
  private axisPinching: boolean = false;
  private axisBase: ImageViewport = emptyImageViewport();
  private axisX: number = 0;
  private axisY: number = 0;
  private axisModifier: ImageAxisModifier = new ImageAxisModifier((event: AxisEvent): void => this.axis(event));

  aboutToAppear(): void { AppStorage.setOrCreate('imagePreviewActive', true); this.sourceChanged(); }
  aboutToDisappear(): void { this.endGestures(); AppStorage.setOrCreate('imagePreviewActive', false); }
  private text(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private sourceChanged(): void { this.decoding = !!this.source; this.failed = false; }
  private ready(): boolean { return !!this.source && !this.failed && this.view.imageWidth > 0 && this.view.imageHeight > 0; }
  private endGestures(): void { this.pinching = false; this.panning = false; this.axisPinching = false; }
  private measure(width: number, height: number): void {
    this.endGestures();
    this.view = resizeImageViewport(this.view, width, height);
  }
  private loaded(width: number, height: number): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) return;
    if (width !== this.view.imageWidth || height !== this.view.imageHeight) this.endGestures();
    this.view = resizeImageViewport(this.view, this.view.width, this.view.height, width, height);
    this.decoding = false;
  }
  private zoom(factor: number): void {
    if (!this.ready()) return;
    this.endGestures();
    this.view = zoomImageViewport(this.view, this.view.scale * factor);
  }
  private fit(): void { this.endGestures(); this.view = fitImageViewport(this.view); }
  private retry(): void { this.sourceChanged(); this.onRetry(); }
  private doubleTap(event: GestureEvent): void {
    if (!this.ready()) return;
    this.endGestures();
    const finger = event.fingerList.find((point: FingerInfo): boolean => point !== undefined);
    this.view = this.view.scale > IMAGE_MIN_ZOOM ? fitImageViewport(this.view) :
      zoomImageViewport(this.view, 2, finger?.localX ?? this.view.width / 2, finger?.localY ?? this.view.height / 2);
  }
  private startPinch(event: GestureEvent): void {
    if (!this.ready()) return;
    this.panning = false; this.pinching = true; this.gestureBase = this.view;
    this.anchorX = event.pinchCenterX; this.anchorY = event.pinchCenterY;
  }
  private updatePinch(event: GestureEvent): void {
    if (!this.pinching) return;
    this.view = zoomImageViewport(this.gestureBase, this.gestureBase.scale * event.scale,
      this.anchorX, this.anchorY, event.pinchCenterX, event.pinchCenterY);
  }
  private startPan(): void {
    if (!this.ready() || this.pinching) return;
    this.panning = true; this.gestureBase = this.view;
  }
  private updatePan(event: GestureEvent): void {
    if (!this.panning || this.pinching) return;
    this.view = panImageViewport(this.gestureBase, this.gestureBase.x + event.offsetX, this.gestureBase.y + event.offsetY);
  }
  private axis(event: AxisEvent): void {
    if (!this.ready()) return;
    if (event.action === AxisAction.END || event.action === AxisAction.CANCEL) { this.endGestures(); return; }
    const scale = deviceInfo.sdkApiVersion >= 21 ? event.getPinchAxisScaleValue() : 0;
    if (scale > 0) {
      if (!this.axisPinching || event.action === AxisAction.BEGIN) {
        this.endGestures(); this.axisPinching = true; this.axisBase = this.view; this.axisX = event.x; this.axisY = event.y;
      }
      this.view = zoomImageViewport(this.axisBase, this.axisBase.scale * scale, this.axisX, this.axisY, event.x, event.y);
    } else {
      this.endGestures();
      const delta = Math.max(-120, Math.min(120, event.getVerticalAxisValue()));
      this.view = zoomImageViewport(this.view, this.view.scale * Math.exp(-delta / 300), event.x, event.y);
    }
  }
  private handleKey(event: KeyEvent): boolean {
    if (event.getModifierKeyState?.(['Alt']) || event.metaKey) return false;
    const code = event.keyCode;
    const close = code === KeyCode.KEYCODE_ESCAPE;
    const plus = code === KeyCode.KEYCODE_PLUS || code === KeyCode.KEYCODE_EQUALS || code === KeyCode.KEYCODE_NUMPAD_ADD;
    const minus = code === KeyCode.KEYCODE_MINUS || code === KeyCode.KEYCODE_NUMPAD_SUBTRACT;
    const reset = code === KeyCode.KEYCODE_0 || code === KeyCode.KEYCODE_NUMPAD_0;
    const horizontal = code === KeyCode.KEYCODE_DPAD_LEFT ? M.touchSize : code === KeyCode.KEYCODE_DPAD_RIGHT ? -M.touchSize : 0;
    const vertical = code === KeyCode.KEYCODE_DPAD_UP ? M.touchSize : code === KeyCode.KEYCODE_DPAD_DOWN ? -M.touchSize : 0;
    if (!close && !plus && !minus && !reset && !horizontal && !vertical) return false;
    if (event.type === KeyType.Down) {
      if (close) this.onClose();
      else if (reset) this.fit();
      else if (plus || minus) this.zoom(plus ? 1.25 : 0.8);
      else { this.endGestures(); this.view = panImageViewport(this.view, this.view.x + horizontal, this.view.y + vertical); }
    }
    return true;
  }

  @Builder private canvas() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.source && !this.failed) {
        Image(this.source).id('image-viewer-content')
          .width(this.view.imageWidth > 0 ? imageDisplaySize(this.view).width : '100%')
          .height(this.view.imageHeight > 0 ? imageDisplaySize(this.view).height : '100%').objectFit(ImageFit.Contain)
          .scale({ x: this.view.scale, y: this.view.scale }).translate({ x: this.view.x, y: this.view.y })
          .draggable(false).hitTestBehavior(HitTestMode.None).accessibilityText(this.name)
          .onComplete((event): void => { if (event) this.loaded(event.width, event.height); })
          .onError((): void => { this.decoding = false; this.failed = true; })
      }
      if (this.busy || this.decoding) {
        LoadingProgress().id('image-viewer-loading').width(M.spaceSection).height(M.spaceSection).hitTestBehavior(HitTestMode.None)
      }
    }.id('image-viewer-viewport').width('100%').layoutWeight(1).clip(true)
      .backgroundColor($r('app.color.component_inset'))
      .onAreaChange((_old: Area, area: Area): void => this.measure(Number(area.width), Number(area.height)))
      .gesture(GestureGroup(GestureMode.Parallel,
        TapGesture({ count: 2 }).onAction((event: GestureEvent): void => this.doubleTap(event)),
        PinchGesture().onActionStart((event: GestureEvent): void => this.startPinch(event))
          .onActionUpdate((event: GestureEvent): void => this.updatePinch(event))
          .onActionEnd((): void => { this.pinching = false; }).onActionCancel((): void => this.endGestures()),
        PanGesture({ fingers: 1, distance: 5 }).onActionStart((): void => this.startPan())
          .onActionUpdate((event: GestureEvent): void => this.updatePan(event))
          .onActionEnd((): void => { this.panning = false; }).onActionCancel((): void => { this.panning = false; })
      ))
      .attributeModifier(this.axisModifier)
  }

  @Builder private closeButton() {
    IconButton({ buttonId: 'image-preview-close', icon: 'close', label: this.text($r('app.string.chat_close_image_preview')),
      onAction: this.onClose })
  }

  build() {
    Column() {
      PageHeader({ title: this.name, level: 3, accessory: this.closeButton.bind(this) })
      this.canvas()
      if (this.error || this.failed) {
        Column({ space: M.spaceXs }) {
          FormFeedback({ message: this.error || this.text($r('app.string.chat_could_not_display_image_reload_to_try_again')), error: true })
          FormAction({ actionId: 'image-preview-retry', label: this.text($r('app.string.chat_reload')), quiet: true, onAction: (): void => this.retry() })
        }.width('100%').padding(M.spaceSm)
      }
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center }) {
        Row({ space: M.spaceXs }) {
          IconButton({ buttonId: 'image-preview-zoom-out', icon: 'minus', label: this.text($r('app.string.image_viewer_zoom_out')),
            available: this.ready() && this.view.scale > IMAGE_MIN_ZOOM, onAction: (): void => this.zoom(0.8) })
          Text(this.text($r('app.string.image_viewer_zoom_percent'), Math.round(this.view.scale * 100)))
            .id('image-preview-scale').fontSize(M.typeBody).fontColor($r('app.color.text_secondary'))
            .constraintSize({ minWidth: M.touchSize }).textAlign(TextAlign.Center).maxLines(1)
          IconButton({ buttonId: 'image-preview-zoom-in', icon: 'plus', label: this.text($r('app.string.image_viewer_zoom_in')),
            available: this.ready() && this.view.scale < IMAGE_MAX_ZOOM, onAction: (): void => this.zoom(1.25) })
        }
        FormAction({ actionId: 'image-preview-fit', label: this.text($r('app.string.image_viewer_fit')), quiet: true,
          available: this.ready(), onAction: (): void => this.fit() })
      }.width('100%').padding(M.spaceSm)
    }.id('image-viewer').width('100%').height('100%').backgroundColor($r('app.color.component_surface'))
      .focusScopeId('image-viewer', true).focusable(true).defaultFocus(true)
      .onAppear((): void => { this.getUIContext().getFocusController().requestFocus('image-viewer'); })
      .onTouch((event: TouchEvent): void => event.stopPropagation())
      .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
  }
}
