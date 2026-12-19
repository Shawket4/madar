import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/widgets.dart';

void main() {
  test('directions start Google Maps navigation to the exact point', () {
    final uri = directionsLink(30.0561, 31.2112);
    expect(uri.host, 'www.google.com');
    expect(uri.path, '/maps/dir/');
    expect(uri.queryParameters, {
      'api': '1',
      'destination': '30.0561,31.2112',
      'travelmode': 'driving',
      'dir_action': 'navigate',
    });
  });

  test('call and WhatsApp reach the same number', () {
    expect(callLink('01000000011').toString(), 'tel:01000000011');
    expect(
      whatsAppLink('01000000011').toString(),
      'https://wa.me/201000000011',
    );
  });
}
