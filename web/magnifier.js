// Sample the original stream, independent of the stage's CSS pan and zoom.
export function createMagnifier(lens, video, zoom) {
  const canvas = lens.querySelector('canvas');
  const cursor = lens.querySelector('svg');
  const width = 192, height = 108;
  const margin = 10, cursorPadding = 26;
  const density = Math.min(2, window.devicePixelRatio || 1);
  canvas.width = width * density;
  canvas.height = height * density;
  lens.style.setProperty('--lens-width', width + 'px');
  lens.style.height = height + 'px';
  let ctx, pos, animation, videoFrame, timeout;
  let below = false;

  function hide() {
    clearTimeout(timeout);
    if (animation != null) cancelAnimationFrame(animation);
    if (videoFrame != null) video.cancelVideoFrameCallback(videoFrame);
    timeout = animation = videoFrame = pos = null;
    lens.hidden = true;
    below = false;
  }

  function draw() {
    animation = null;
    if (!pos) return;
    const { videoWidth, videoHeight } = video;
    if (!zoom.frame || !videoWidth || !videoHeight || video.readyState < 2) return hide();
    ctx ??= canvas.getContext('2d');
    if (!ctx) return hide();

    // Aim for a readable desktop width on both portrait and landscape phones.
    const factor = Math.min(5, Math.max(2, 1800 / zoom.frame.width));
    const scale = factor * zoom.frame.width / videoWidth;
    const x = pos.x * videoWidth * scale;
    const y = pos.y * videoHeight * scale;
    // Near edges, shift the hotspot within the lens to keep more content visible.
    const left = Math.max(-cursorPadding, Math.min(x - width / 2, videoWidth * scale - width + cursorPadding));
    const top = Math.max(-cursorPadding, Math.min(y - height / 2, videoHeight * scale - height + cursorPadding));
    ctx.setTransform(canvas.width / width, 0, 0, canvas.height / height, 0, 0);
    ctx.clearRect(0, 0, width, height);
    // Clip the source rectangle explicitly when the lens extends past the stream.
    const sx = Math.max(0, left), sy = Math.max(0, top);
    const w = Math.min(left + width, videoWidth * scale) - sx;
    const h = Math.min(top + height, videoHeight * scale) - sy;
    ctx.drawImage(video, sx / scale, sy / scale, w / scale, h / scale, sx - left, sy - top, w, h);
    cursor.style.left = x - left + 'px';
    cursor.style.top = y - top + 'px';
    lens.hidden = false;

    // Keep a stationary crop live, even when the remote pointer hasn't moved.
    if (!video.requestVideoFrameCallback) animation = requestAnimationFrame(draw);
    else if (videoFrame == null) {
      videoFrame = video.requestVideoFrameCallback(() => {
        videoFrame = null;
        if (animation == null) draw();
      });
    }
  }

  function update(x, y, point, moved, held) {
    if (!pos && !moved) return;
    const { viewport, keyboardInset, scale } = zoom;
    const bottom = viewport.height - keyboardInset - margin;
    const gap = Math.min(32, (bottom - margin) / 2 - height);
    if (scale >= 2.5 || gap < 12 || viewport.width < width + 2 * margin ||
        x < 0 || x > viewport.width || y < 0 || y > bottom + margin) return hide();

    // Leave some slack before switching back so small movements don't flip the lens.
    const aboveFits = y >= margin + height + gap;
    const belowFits = y + gap + height <= bottom;
    below = belowFits && (!aboveFits || (below && y < margin + height + gap + 28));
    lens.style.setProperty('--lens-x', x - width / 2 + 'px');
    lens.style.top = (below ? y + gap : y - gap - height) + 'px';
    pos = point;
    if (animation == null) animation = requestAnimationFrame(draw);
    if (held) {
      clearTimeout(timeout);
      timeout = null;
    } else {
      timeout ??= setTimeout(hide, 1000);
    }
  }

  return { update, hide };
}
