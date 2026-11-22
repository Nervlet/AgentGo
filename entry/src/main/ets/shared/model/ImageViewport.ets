export const IMAGE_MIN_ZOOM: number = 1;
export const IMAGE_MAX_ZOOM: number = 8;

export interface ImageViewport {
  width: number;
  height: number;
  imageWidth: number;
  imageHeight: number;
  scale: number;
  x: number;
  y: number;
}

export interface ImageDisplaySize {
  width: number;
  height: number;
}

export function emptyImageViewport(): ImageViewport {
  return { width: 0, height: 0, imageWidth: 0, imageHeight: 0, scale: 1, x: 0, y: 0 };
}

export function imageDisplaySize(view: ImageViewport): ImageDisplaySize {
  if (view.width <= 0 || view.height <= 0 || view.imageWidth <= 0 || view.imageHeight <= 0) return { width: 0, height: 0 };
  const fit = Math.min(view.width / view.imageWidth, view.height / view.imageHeight);
  return { width: view.imageWidth * fit, height: view.imageHeight * fit };
}

function copyImageViewport(view: ImageViewport, scale: number, x: number, y: number): ImageViewport {
  return { width: view.width, height: view.height, imageWidth: view.imageWidth, imageHeight: view.imageHeight, scale, x, y };
}

function boundedImageViewport(view: ImageViewport): ImageViewport {
  const size = imageDisplaySize(view);
  const limitX = Math.max(0, (size.width * view.scale - view.width) / 2);
  const limitY = Math.max(0, (size.height * view.scale - view.height) / 2);
  return copyImageViewport(view, view.scale, Math.max(-limitX, Math.min(limitX, view.x)), Math.max(-limitY, Math.min(limitY, view.y)));
}

/** Keep the same image point at the center when folding, resizing, or replacing a thumbnail with its original. */
export function resizeImageViewport(view: ImageViewport, width: number, height: number,
  imageWidth: number = view.imageWidth, imageHeight: number = view.imageHeight): ImageViewport {
  if (![width, height, imageWidth, imageHeight].every((value: number): boolean => Number.isFinite(value) && value >= 0)) return view;
  if ((width === 0 || height === 0) && view.width > 0 && view.height > 0) return view;
  const before = imageDisplaySize(view);
  const next: ImageViewport = { width, height, imageWidth, imageHeight, scale: view.scale, x: view.x, y: view.y };
  const after = imageDisplaySize(next);
  next.x = before.width > 0 ? view.x * after.width / before.width : 0;
  next.y = before.height > 0 ? view.y * after.height / before.height : 0;
  return boundedImageViewport(next);
}

/** Anchor is in viewport-local vp. A moving pinch center can translate and zoom in the same update. */
export function zoomImageViewport(view: ImageViewport, scale: number, anchorX: number = view.width / 2,
  anchorY: number = view.height / 2, centerX: number = anchorX, centerY: number = anchorY): ImageViewport {
  if (![scale, anchorX, anchorY, centerX, centerY].every((value: number): boolean => Number.isFinite(value)) || scale <= 0) return view;
  const nextScale = Math.max(IMAGE_MIN_ZOOM, Math.min(IMAGE_MAX_ZOOM, scale));
  const ratio = nextScale / view.scale;
  return boundedImageViewport(copyImageViewport(view, nextScale,
    centerX - view.width / 2 - (anchorX - view.width / 2 - view.x) * ratio,
    centerY - view.height / 2 - (anchorY - view.height / 2 - view.y) * ratio));
}

export function panImageViewport(view: ImageViewport, x: number, y: number): ImageViewport {
  if (!Number.isFinite(x) || !Number.isFinite(y)) return view;
  return boundedImageViewport(copyImageViewport(view, view.scale, x, y));
}

export function fitImageViewport(view: ImageViewport): ImageViewport {
  return copyImageViewport(view, IMAGE_MIN_ZOOM, 0, 0);
}
