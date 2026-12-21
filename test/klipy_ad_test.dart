import 'package:flexiyo/services/klipy_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('KlipyAd derives cacheKey from PubAPIAd id, callback UUID, or hash', () {
    final pubAd = KlipyAd(
      htmlContent:
          '<span class="PubAPIAd" id="pub-ad-12345"><iframe src="https://ads.example"></iframe></span>',
    );
    expect(pubAd.cacheKey, 'pub_pub-ad-12345');
    expect(pubAd.width, 300);
    expect(pubAd.height, 250);

    final pubAdReversedAttrs = KlipyAd(
      htmlContent:
          '<span id="rev-99" class="wrapper PubAPIAd"><iframe src="https://ads.example"></iframe></span>',
    );
    expect(pubAdReversedAttrs.cacheKey, 'pub_rev-99');

    final callbackAd = KlipyAd(
      htmlContent:
          '<img alt="klipy-pixel" src="https://api-asia-south1.klipy.com/api/v1/advertisements/callback/used/550e8400-e29b-41d4-a716-446655440000">',
    );
    expect(callbackAd.cacheKey, 'cb_550e8400-e29b-41d4-a716-446655440000');

    final fallbackHtml = '<div>plain ad markup</div>';
    final fallbackAd = KlipyAd(htmlContent: fallbackHtml);
    expect(fallbackAd.cacheKey, 'html_${fallbackHtml.hashCode}');
  });

  test('parseItems skips malformed ads and defaults invalid dimensions', () {
    final items = KlipyService.parseItems({
      'data': {
        'data': [
          {'type': 'ad', 'content': ''},
          {'type': 'ad', 'content': '   '},
          {'type': 'ad', 'content': 42},
          {'type': 'ad'},
          {
            'type': 'ad',
            'width': 0,
            'height': -10,
            'content':
                '<html><body><span class="PubAPIAd" id="abc"></span></body></html>',
          },
          {
            'type': 'gif',
            'slug': 'wave',
            'file': {
              'md': {
                'gif': {'url': 'https://cdn.klipy.com/wave.gif'}
              }
            }
          },
          {
            'type': 'ad',
            'width': 320,
            'height': 180,
            'content': '<div>valid ad</div>',
          },
        ]
      }
    });

    expect(items.length, 3);
    expect(items[0], isA<KlipyAd>());
    final firstAd = items[0] as KlipyAd;
    expect(firstAd.width, 300);
    expect(firstAd.height, 250);
    expect(firstAd.cacheKey, 'pub_abc');

    expect(items[1], isA<KlipyGif>());
    expect((items[1] as KlipyGif).slug, 'wave');

    expect(items[2], isA<KlipyAd>());
    final secondAd = items[2] as KlipyAd;
    expect(secondAd.width, 320);
    expect(secondAd.height, 180);
  });

  test('buildQueryParameters includes hashed customer_id and device metrics',
      () {
    final params = KlipyService.buildQueryParameters(
      userId: 'raw-user-id-123',
      page: 2,
      perPage: 24,
      query: 'cats',
      adMinWidth: 50,
      adMaxWidth: 180,
      adMinHeight: 50,
      adMaxHeight: 133,
      metrics: const KlipyDeviceMetrics(
        locale: 'in',
        language: 'en',
        deviceWidth: 1080,
        deviceHeight: 2400,
        pixelRatio: 2.75,
        adOs: 'android',
        adOsVersion: '14',
        adMake: 'Google',
        adModel: 'Pixel 8',
        adHwv: 'shiba',
        connectionType: 2,
      ),
    );

    expect(params['customer_id'], isNot('raw-user-id-123'));
    expect(params['customer_id'],
        KlipyService.customerIdForUser('raw-user-id-123'));
    expect(params['page'], 2);
    expect(params['per_page'], 24);
    expect(params['q'], 'cats');
    expect(params['locale'], 'in');
    expect(params['content_filter'], 'high');
    expect(params['ad-min-width'], 50);
    expect(params['ad-max-width'], 180);
    expect(params['ad-min-height'], 50);
    expect(params['ad-max-height'], 133);
    expect(params['ad-os'], 'android');
    expect(params['ad-osv'], '14');
    expect(params['ad-make'], 'Google');
    expect(params['ad-model'], 'Pixel 8');
    expect(params['ad-hwv'], 'shiba');
    expect(params['ad-device-w'], 1080);
    expect(params['ad-device-h'], 2400);
    expect(params['ad-pxratio'], 2.75);
    expect(params['ad-language'], 'en');
    expect(params['ad-connection-type'], 2);
  });
}
