/// What the phone's other apps are asked: a call, WhatsApp, Google Maps.
library;

import 'package:url_launcher/url_launcher.dart';

Uri callLink(String phone) => Uri(scheme: 'tel', path: phone);

/// WhatsApp wants the country's code first, and no zeros before it.
Uri whatsAppLink(String phone, String text) =>
    Uri.https('wa.me', '/${_abroad(phone)}', {'text': text});

/// An Egyptian number as it is dialled here gets Egypt's 20. One written for
/// abroad, with a plus or two zeros, has its country's code already.
String _abroad(String phone) {
  final said = phone.replaceAll(RegExp(r'[^\d+]'), '');
  if (said.startsWith('+')) return said.substring(1);
  if (said.startsWith('00')) return said.substring(2);
  if (said.startsWith('0')) return '20${said.substring(1)}';
  // Without its zero a number of ours has ten digits at most.
  return said.length > 10 ? said : '20$said';
}

Uri googleWay(double lat, double lng) =>
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '$lat,$lng',
      'travelmode': 'two-wheeler',
      'dir_action': 'navigate',
    });

Uri googleSearch(String address) => Uri.https(
  'www.google.com',
  '/maps/search/',
  {'api': '1', 'query': address},
);

Future<bool> openLink(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Exception {
    return false;
  }
}
