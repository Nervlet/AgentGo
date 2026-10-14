import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FeedbackDraft, FeedbackImage, emptyFeedbackDraft, validFeedbackDraft, validFeedbackImage,
  feedbackImageExtension, MAX_FEEDBACK_IMAGES, MAX_FEEDBACK_IMAGE_BYTES } from '../model/FeedbackDraft';
import { readSettingsFile, writeSettingsFile } from '../../../core/storage/SettingsFile';

export class FeedbackDraftStore {
  // Keep a failed text save available when navigating away; attachments are retained only by the caller after rollback.
  private static pendingPath: string = '';
  private static pendingDraft?: FeedbackDraft;
  private context: common.UIAbilityContext;
  private path: string;
  constructor(context: common.UIAbilityContext) { this.context = context; this.path = context.filesDir + '/feedback-draft-v1.json'; }
  load(): FeedbackDraft {
    if (this.hasPending()) return JSON.parse(JSON.stringify(FeedbackDraftStore.pendingDraft)) as FeedbackDraft;
    const text = readSettingsFile(this.path, 49152);
    if (text === undefined) return emptyFeedbackDraft();
    const draft = JSON.parse(text) as FeedbackDraft;
    if (!validFeedbackDraft(draft)) throw new Error(localized($r('app.string.settings_cannot_read_the_feedback_draft_the_original_file_is_preserved_77')));
    return draft;
  }
  save(draft: FeedbackDraft): void {
    if (!validFeedbackDraft(draft)) throw new Error(localized($r('app.string.settings_invalid_draft_format_check_the_text_and_screenshots_78')));
    writeSettingsFile(this.path, JSON.stringify(draft));
    if (FeedbackDraftStore.pendingPath === this.path) FeedbackDraftStore.pendingDraft = undefined;
  }
  retain(draft: FeedbackDraft): void {
    if (!validFeedbackDraft(draft)) return;
    FeedbackDraftStore.pendingPath = this.path;
    FeedbackDraftStore.pendingDraft = JSON.parse(JSON.stringify(draft)) as FeedbackDraft;
  }
  hasPending(): boolean { return FeedbackDraftStore.pendingPath === this.path && FeedbackDraftStore.pendingDraft !== undefined; }
  imagePath(image: FeedbackImage): string {
    if (!validFeedbackImage(image)) throw new Error(localized($r('app.string.settings_invalid_screenshot_identifier_79')));
    return this.context.filesDir + '/feedback-images/' + image.id + '.' + image.extension;
  }
  async mailAttachments(images: FeedbackImage[]): Promise<string[]> {
    if (images.length > MAX_FEEDBACK_IMAGES) throw new Error(localized($r('app.string.settings_add_up_to_3_screenshots_80')));
    const uris: string[] = [];
    for (const image of images) {
      const path = this.imagePath(image);
      try {
        const stat = await fileIo.stat(path);
        if (!stat.isFile() || stat.size !== image.size) throw new Error(localized($r('app.string.settings_the_screenshot_has_changed_81')));
      } catch (_) { throw new Error(localized($r('app.string.settings_cannot_read_the_screenshot_remove_it_and_add_it_again_82'))); }
      uris.push(fileUri.getUriFromPath(path));
    }
    return uris;
  }
  async select(remaining: number): Promise<string[]> {
    if (remaining <= 0) return [];
    return new picker.DocumentViewPicker(this.context).select({ maxSelectNumber: Math.min(remaining, MAX_FEEDBACK_IMAGES),
      fileSuffixFilters: [localized($r('app.string.settings_images_png_jpg_jpeg_webp_83'))] });
  }
  async prepare(uri: string): Promise<FeedbackImage> {
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let image: FeedbackImage | undefined;
    try {
      const stat = await fileIo.stat(source.fd);
      if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_FEEDBACK_IMAGE_BYTES) throw new Error(localized($r('app.string.settings_each_screenshot_must_be_5_mb_or_smaller_84')));
      const header = new Uint8Array(12);
      const count = await fileIo.read(source.fd, header.buffer, { offset: 0, length: 12 });
      const extension = feedbackImageExtension(header.slice(0, count));
      if (!extension) throw new Error(localized($r('app.string.settings_choose_a_png_jpg_or_webp_image_85')));
      image = { id: util.generateRandomUUID(), name: new fileUri.FileUri(uri).name.replace(/[\x00-\x1f/\\]/g, '_').slice(0, 180), size: stat.size, extension };
      const directory = this.context.filesDir + '/feedback-images';
      if (!(await fileIo.access(directory))) await fileIo.mkdir(directory);
      await fileIo.copyFile(source.fd, this.imagePath(image));
      if ((await fileIo.stat(this.imagePath(image))).size !== stat.size) throw new Error(localized($r('app.string.settings_screenshot_copy_incomplete_try_again_86')));
      return image;
    } catch (error) { if (image) await this.remove(image); throw error as Error; }
    finally { await fileIo.close(source); }
  }
  async remove(image: FeedbackImage): Promise<void> {
    try { await fileIo.unlink(this.imagePath(image)); } catch (_) {}
  }
}
