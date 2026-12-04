import 'dart:typed_data';

import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/services/cutout/mask_postprocess.dart';
import 'package:flexiyo/services/cutout/prompt_geometry.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PromptGeometry generates box, interior positive, and exterior negative prompts', () {
    final poly = [
      const Offset(200, 200),
      const Offset(600, 200),
      const Offset(600, 600),
      const Offset(200, 600),
    ];
    final prompts = PromptGeometry.buildSamPrompts(
      poly,
      extraPoints1024: const [SamPointPrompt(x: 350, y: 350, label: 1)],
    );

    expect(prompts.numPoints, greaterThanOrEqualTo(12));
    expect(prompts.labels[prompts.numPoints - 2], 2.0);
    expect(prompts.labels[prompts.numPoints - 1], 3.0);
    expect(prompts.labels.where((l) => l == 1.0).length, 5);
    expect(prompts.labels.where((l) => l == 0.0).length, 8);
  });

  test('mask post-processing upsamples, feathers, and composites 6px outline', () {
    final logits = Float32List(256 * 256)..fillRange(0, 256 * 256, -4.0);
    for (int y = 64; y < 192; y++) {
      for (int x = 64; x < 192; x++) {
        logits[y * 256 + x] = 4.0;
      }
    }

    final up = upsampleLogitsBilinear(logits, 256, 256, 400, 300, 1024, 768);
    expect(up.length, 400 * 300);

    final soft = logitsToSoftAlpha(up, CutoutPostprocessConfig.threshold);
    final feathered = gaussianFeatherAlpha(
      soft,
      400,
      300,
      CutoutPostprocessConfig.featherPx,
    );
    expect(feathered[150 * 400 + 200], 255);
    expect(feathered[0], 0);

    final srcRgba = Uint8List(400 * 300 * 4)..fillRange(0, 400 * 300 * 4, 200);
    final stickerRgba = composeCutoutRgba(
      srcRgba,
      feathered,
      400,
      300,
      whiteOutline: true,
    );
    expect(stickerRgba.length, 400 * 300 * 4);
  });

  test('KlipyService stickers parsing excludes ads and preserves sticker flag', () {
    final items = KlipyService.parseItems(
      {
        'data': {
          'data': [
            {'type': 'ad', 'content': '<div>ad</div>'},
            {
              'type': 'sticker',
              'slug': 'cool-cat',
              'file': {
                'md': {
                  'webp': {'url': 'https://cdn.example/cat.webp', 'width': 256, 'height': 256}
                }
              }
            }
          ]
        }
      },
      isSticker: true,
      allowAds: false,
    );

    expect(items.length, 1);
    final sticker = items.first as KlipyGif;
    expect(sticker.isSticker, isTrue);
    expect(sticker.slug, 'cool-cat');
  });

  test('Message.formatPreview formats FYGIF and raw JSON sticker/GIF payloads', () {
    const gifPayload = KlipyGif(
      slug: 'dance',
      url: 'https://cdn.example/dance.gif',
      previewUrl: 'https://cdn.example/dance_sm.gif',
    );
    const stickerPayload = KlipyGif(
      slug: 'wave',
      url: 'https://cdn.example/wave.webp',
      previewUrl: 'https://cdn.example/wave_sm.webp',
      isSticker: true,
    );

    expect(Message.formatPreview(gifPayload.toMessagePayload()), 'Sent a GIF');
    expect(
      Message.formatPreview(stickerPayload.toMessagePayload()),
      'Sent a sticker',
    );
    expect(
      Message.formatPreview(
        '{"slug":"legacy","url":"https://cdn.example/a.webp","isSticker":true}',
      ),
      'Sent a sticker',
    );
    expect(
      Message.formatPreview(
        '{"slug":"legacy","url":"https://cdn.example/a.gif"}',
      ),
      'Sent a GIF',
    );
    expect(Message.formatPreview('Hello world'), 'Hello world');
  });
}
