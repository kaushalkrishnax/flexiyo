/**
 * Procedural high-detail test images for offline benchmarking:
 * - overlapping: overlapping objects with distinct & shared boundaries
 * - furry: fuzzy creature / stray hair & fur wisps on textured background
 * - lowcontrast: muted tone-on-tone subject with subtle edge contrast
 */

export function generatePresetDataUrl(kind) {
  const w = 960;
  const h = 720;
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d');

  if (kind === 'overlapping') {
    const bg = ctx.createLinearGradient(0, 0, w, h);
    bg.addColorStop(0, '#1e293b');
    bg.addColorStop(1, '#334155');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    // Table surface
    ctx.fillStyle = '#475569';
    ctx.fillRect(0, 470, w, 250);

    // Background vase
    ctx.fillStyle = '#0ea5e9';
    ctx.beginPath();
    ctx.ellipse(360, 340, 110, 175, 0, 0, Math.PI * 2);
    ctx.fill();

    // Foreground coffee mug overlapping the vase
    ctx.fillStyle = '#f97316';
    ctx.beginPath();
    ctx.roundRect(410, 290, 210, 230, 28);
    ctx.fill();
    ctx.strokeStyle = '#f97316';
    ctx.lineWidth = 24;
    ctx.beginPath();
    ctx.arc(635, 405, 52, -Math.PI / 2, Math.PI / 2);
    ctx.stroke();

    // Rim highlight
    ctx.fillStyle = '#fdba74';
    ctx.beginPath();
    ctx.ellipse(515, 300, 96, 22, 0, 0, Math.PI * 2);
    ctx.fill();
  } else if (kind === 'furry') {
    const bg = ctx.createRadialGradient(w * 0.5, h * 0.45, 60, w * 0.5, h * 0.5, 560);
    bg.addColorStop(0, '#3f6212');
    bg.addColorStop(1, '#1a2e05');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    // Subtle bokeh leaves
    for (let i = 0; i < 40; i++) {
      ctx.fillStyle = `rgba(163, 230, 53, ${0.05 + (i % 5) * 0.02})`;
      ctx.beginPath();
      ctx.arc((i * 197) % w, (i * 131) % h, 24 + (i % 4) * 14, 0, Math.PI * 2);
      ctx.fill();
    }

    const cx = 480;
    const cy = 370;
    const rx = 165;
    const ry = 185;

    // Ears
    ctx.fillStyle = '#d97706';
    ctx.beginPath();
    ctx.moveTo(cx - 125, cy - 110);
    ctx.lineTo(cx - 155, cy - 245);
    ctx.lineTo(cx - 35, cy - 165);
    ctx.closePath();
    ctx.fill();

    ctx.beginPath();
    ctx.moveTo(cx + 125, cy - 110);
    ctx.lineTo(cx + 155, cy - 245);
    ctx.lineTo(cx + 35, cy - 165);
    ctx.closePath();
    ctx.fill();

    // Main head
    ctx.fillStyle = '#f59e0b';
    ctx.beginPath();
    ctx.ellipse(cx, cy, rx, ry, 0, 0, Math.PI * 2);
    ctx.fill();

    // Stray fur wisps around perimeter
    ctx.lineCap = 'round';
    for (let a = 0; a < 220; a++) {
      const ang = (a / 220) * Math.PI * 2;
      const sx = cx + Math.cos(ang) * (rx - 8);
      const sy = cy + Math.sin(ang) * (ry - 8);
      const len = 14 + ((a * 37) % 24);
      const ex = cx + Math.cos(ang + 0.05) * (rx + len);
      const ey = cy + Math.sin(ang + 0.05) * (ry + len);
      ctx.strokeStyle = a % 3 === 0 ? '#fde68a' : '#d97706';
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.moveTo(sx, sy);
      ctx.lineTo(ex, ey);
      ctx.stroke();
    }

    // Eyes & nose
    ctx.fillStyle = '#1c1917';
    ctx.beginPath();
    ctx.arc(cx - 58, cy - 22, 16, 0, Math.PI * 2);
    ctx.arc(cx + 58, cy - 22, 16, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = '#451a03';
    ctx.beginPath();
    ctx.ellipse(cx, cy + 32, 22, 14, 0, 0, Math.PI * 2);
    ctx.fill();
  } else {
    // lowcontrast
    const bg = ctx.createLinearGradient(0, 0, 0, h);
    bg.addColorStop(0, '#64748b');
    bg.addColorStop(1, '#475569');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    // Subject in close slate-gray tones
    ctx.fillStyle = '#738296';
    ctx.beginPath();
    ctx.ellipse(480, 380, 150, 200, -0.15, 0, Math.PI * 2);
    ctx.fill();

    ctx.fillStyle = '#7c8b9f';
    ctx.beginPath();
    ctx.arc(465, 210, 82, 0, Math.PI * 2);
    ctx.fill();
  }

  return canvas.toDataURL('image/png');
}
