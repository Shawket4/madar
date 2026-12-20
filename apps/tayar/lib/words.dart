import 'package:flutter/widgets.dart';
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/models.dart';

/// Every word on screen, English then Arabic. They move to madar-core's
/// `i18n.rs`, where the other apps keep theirs, once this app has a core.
const Map<String, (String, String)> words = {
  'app': ('Tayar', 'طيار'),
  'app.by': ('by Madar', 'من مدار'),
  'app.tagline': (
    'Every delivery, from the branch to the door.',
    'كل توصيلة، من الفرع لحد الباب.',
  ),
  'app.demo': (
    'Demo: the orders, shops and people are made up.',
    'نسخة تجريبية: الطلبات والمحلات والأشخاص غير حقيقيين.',
  ),
  'close': ('Close', 'إغلاق'),
  'back': ('Back', 'رجوع'),
  'done': ('Done', 'تم'),

  'sign_in.title': ('Sign in', 'تسجيل الدخول'),
  'sign_in.phone': ('Mobile number', 'رقم الموبايل'),
  'sign_in.phone_help': (
    'We send a code to your WhatsApp.',
    'هنبعت لك كود على واتساب.',
  ),
  'sign_in.send': ('Send code', 'إرسال الكود'),
  'sign_in.code': ('6-digit code', 'الكود من 6 أرقام'),
  'sign_in.code_help': ('Sent to {phone}', 'اتبعت على {phone}'),
  'sign_in.verify': ('Sign in', 'دخول'),
  'sign_in.change': ('Change number', 'تغيير الرقم'),
  'sign_in.demo': (
    'Demo: use any number starting with 01, then any 6 digits. Nothing is sent.',
    'نسخة تجريبية: أي رقم يبدأ بـ 01، وبعده أي 6 أرقام. مفيش رسالة هتتبعت.',
  ),

  'tab.orders': ('Orders', 'الطلبات'),
  'tab.cash': ('Cash', 'النقدية'),
  'tab.history': ('History', 'السجل'),

  'online.on': ('You are online', 'أنت متاح'),
  'online.on_help': (
    'New orders reach you here.',
    'الطلبات الجديدة هتوصلك هنا.',
  ),
  'online.off': ('You are offline', 'أنت غير متاح'),
  'online.off_help': (
    'Go online to receive orders.',
    'ابدأ عشان تستقبل طلبات.',
  ),
  'online.start': ('Go online', 'ابدأ'),
  'online.stop': ('Go offline', 'توقف'),

  'offer.title': ('New order', 'طلب جديد'),
  'offer.accept': ('Accept', 'قبول'),
  'offer.decline': ('Decline', 'رفض'),
  'offer.left': ('{seconds}s left', 'باقي {seconds} ث'),
  'offer.arrived': ('New order from {shop}', 'طلب جديد من {shop}'),
  'offer.view': ('View', 'عرض'),

  'orders.mine': ('Your orders', 'طلباتك'),
  'orders.waiting': ('Waiting for orders', 'في انتظار الطلبات'),
  'orders.waiting_help': (
    'Keep the app open. A new order shows up here.',
    'خلي التطبيق مفتوح. الطلب الجديد هيظهر هنا.',
  ),
  'orders.none': ('No orders', 'مفيش طلبات'),

  'stage.preparing': ('Preparing', 'بيتحضر'),
  'stage.ready': ('Ready to pick up', 'جاهز للاستلام'),
  'stage.carrying': ('On the way', 'في الطريق'),
  'stage.returning': ('Return to branch', 'يرجع الفرع'),
  'stage.delivered': ('Delivered', 'اتسلم'),
  'stage.returned': ('Returned', 'رجع الفرع'),

  'order.title': ('Order {ref}', 'طلب {ref}'),
  'order.gone': ('This order is no longer yours', 'الطلب ده مبقاش معاك'),
  'order.pickup': ('Pick up from', 'الاستلام من'),
  'order.drop': ('Deliver to', 'التوصيل إلى'),
  'order.return_to': ('Return to', 'الرجوع إلى'),
  'order.ready_at': ('Ready about {time}', 'هيجهز حوالي {time}'),
  'order.directions': ('Directions', 'الاتجاهات'),
  'order.call': ('Call', 'اتصال'),
  'order.whatsapp': ('WhatsApp', 'واتساب'),
  'map.open': ('Open the map', 'افتح الخريطة'),
  'nav.starting': ('Finding where you are', 'بنحدد مكانك'),
  'nav.min': ('{n} min', '{n} د'),
  'nav.arrive_at': ('Arrive {time}', 'الوصول {time}'),
  'nav.finding': ('Finding the road', 'بندور على الطريق'),
  'nav.recentre': ('Follow me', 'تابع مكاني'),
  'nav.arrived': ('You have arrived', 'وصلت'),
  'nav.back_to_order': ('Back to the order', 'رجوع للطلب'),
  'nav.retry': ('Try again', 'حاول تاني'),
  'nav.settings': ('Open settings', 'افتح الإعدادات'),
  'nav.google_maps': ('Open Google Maps', 'افتح خرائط جوجل'),
  'nav.locationOff': (
    'Turn on location on this phone.',
    'شغّل خدمة الموقع على الموبايل.',
  ),
  'nav.locationDenied': (
    'Allow location to see yourself on the way.',
    'اسمح بالموقع عشان تشوف نفسك على الطريق.',
  ),
  'nav.locationBlocked': (
    'Location is blocked for Tayar. Allow it in settings.',
    'الموقع ممنوع لطيار. اسمح بيه من الإعدادات.',
  ),
  'nav.noFix': (
    'The phone cannot find where you are yet.',
    'الموبايل لسه مش قادر يحدد مكانك.',
  ),
  'order.items': ('In the bag', 'محتويات الطلب'),
  'order.items_total': ('Items', 'المنتجات'),
  'order.customer': ('Customer', 'العميل'),
  'order.no_place': (
    'No location on the map. Call the customer for the way.',
    'مفيش موقع على الخريطة. اتصل بالعميل واسأله عن الطريق.',
  ),
  'order.pay': ('You earn', 'نصيبك'),
  'order.fee': ('Delivery fee', 'رسوم التوصيل'),
  'order.total': ('Total', 'الإجمالي'),
  'order.from_phone': ('Ordered by phone', 'طلب بالتليفون'),
  'order.from_online': ('Ordered online', 'طلب أونلاين'),
  'order.km': ('{km} km', '{km} كم'),

  'pay.cash': ('Collect cash', 'تحصيل نقدي'),
  'pay.card': ('Collect by card', 'تحصيل بالكارت'),
  'pay.paid': ('Already paid', 'مدفوع'),

  'act.pick_up': ('I picked it up', 'استلمت الطلب'),
  'act.early_title': ('Do you have the order?', 'الطلب معاك؟'),
  'act.early_body': (
    'The shop has not marked it ready yet.',
    'المحل لسه ما أكدش إنه جاهز.',
  ),
  'act.early_yes': ('Yes, I have it', 'أيوه، معايا'),
  'act.not_yet': ('Not yet', 'لسه'),
  'act.deliver': ('Delivered', 'تم التسليم'),
  'act.cash_title': ('Collect {amount} in cash', 'حصّل {amount} نقدي'),
  'act.card_title': ('Collect {amount} by card', 'حصّل {amount} بالكارت'),
  'act.paid_title': ('Nothing to collect', 'مفيش مبلغ للتحصيل'),
  'act.deliver_body': (
    'Confirm once {name} has the order.',
    'أكد بعد ما {name} يستلم الطلب.',
  ),
  'act.collected': ('Collected', 'حصّلت'),
  'act.fail': ('Could not deliver', 'تعذر التسليم'),
  'act.give_back': ('Give this order back', 'التنازل عن الطلب'),
  'act.give_back_title': ('Give this order back?', 'تتنازل عن الطلب؟'),
  'act.give_back_body': ('It goes to another rider.', 'هيروح لطيار تاني.'),
  'act.give_back_yes': ('Give it back', 'تنازل'),
  'act.keep': ('Keep it', 'خليه معايا'),
  'act.returned': ('I returned it to the branch', 'رجعته للفرع'),
  'done.delivered': ('Order {ref} delivered', 'طلب {ref} اتسلم'),
  'done.returned': ('Order {ref} returned', 'طلب {ref} رجع الفرع'),

  'fail.title': ('What happened?', 'إيه اللي حصل؟'),
  'fail.help': ('The order goes back to the branch.', 'الطلب هيرجع الفرع.'),
  'fail.noAnswer': ('The customer did not answer', 'العميل ما ردش'),
  'fail.wrongAddress': ('The address is wrong', 'العنوان غلط'),
  'fail.refused': ('The customer refused it', 'العميل رفض الطلب'),
  'fail.other': ('Something else', 'سبب تاني'),

  'cash.held': ('Cash you are carrying', 'النقدية اللي معاك'),
  'cash.held_help': (
    'Hand it in at each branch. It leaves here once the cashier takes it in.',
    'سلّمها لكل فرع. هتختفي من هنا لما الكاشير يستلمها.',
  ),
  'cash.none': ('No cash to hand in', 'مفيش نقدية للتسليم'),
  'cash.none_help': (
    'Cash you collect shows here until you hand it in.',
    'اللي تحصّله هيظهر هنا لحد ما تسلّمه.',
  ),
  'cash.orders': ('Orders: {count}', 'الطلبات: {count}'),
  'today.title': ('Today', 'النهارده'),
  'today.deliveries': ('Deliveries', 'التوصيلات'),
  'today.pay': ('You earned', 'كسبت'),

  'history.today': ('Today', 'النهارده'),
  'history.yesterday': ('Yesterday', 'امبارح'),
  'history.hidden': (
    'The shop does not show past orders',
    'المحل مش بيعرض الطلبات القديمة',
  ),
  'history.none': ('Nothing delivered yet', 'مفيش توصيلات لسه'),
  'history.none_help': (
    'Orders you finish show here.',
    'الطلبات اللي تخلصها هتظهر هنا.',
  ),

  'settings.shops': ('You deliver for', 'بتوصّل لـ'),
  'settings.language': ('Language', 'اللغة'),
  'settings.theme': ('Appearance', 'المظهر'),
  'settings.light': ('Light', 'فاتح'),
  'settings.dark': ('Dark', 'داكن'),
  'settings.system': ('System', 'النظام'),
  'settings.sign_out': ('Sign out', 'تسجيل الخروج'),
  'settings.sign_out_title': ('Sign out?', 'تسجيل الخروج؟'),
  'settings.sign_out_body': (
    'You go offline, and no orders reach you until you sign in again.',
    'هتبقى غير متاح، ومفيش طلبات هتوصلك لحد ما تدخل تاني.',
  ),
  'settings.sign_out_demo': (
    'In this demo, your orders and cash start over.',
    'في النسخة التجريبية، الطلبات والنقدية هتبدأ من الأول.',
  ),
  'settings.stay': ('Stay', 'البقاء'),
  'settings.busy': (
    'Finish the orders you have first.',
    'خلّص الطلبات اللي معاك الأول.',
  ),

  'error.badPhone': (
    'Enter an 11-digit mobile number starting with 01.',
    'اكتب رقم موبايل من 11 رقم يبدأ بـ 01.',
  ),
  'error.badCode': (
    'This code is not right. Enter the 6 digits we sent.',
    'الكود مش صح. اكتب الـ 6 أرقام اللي بعتناهم.',
  ),
  'error.notRegistered': (
    'This number is not registered as a rider. Ask the shop to add you.',
    'الرقم ده مش متسجل كطيار. اطلب من المحل يضيفك.',
  ),
  'error.codeWait': (
    'A code was just sent. Wait a minute, then ask again.',
    'لسه باعتين كود. استنى دقيقة واطلب تاني.',
  ),
  'error.codeExpired': (
    'This code has expired. Ask for a new one.',
    'الكود انتهى. اطلب كود جديد.',
  ),
  'error.signedOut': (
    'You were signed out. Sign in again with your number.',
    'اتسجل خروجك. ادخل تاني برقمك.',
  ),
  'error.noConnection': (
    'No connection to Madar. Trying again.',
    'مفيش اتصال بمدار. بنحاول تاني.',
  ),
  'error.offerGone': (
    'This order is no longer available.',
    'الطلب ده مبقاش متاح.',
  ),
  'error.tooMany': (
    'You have 3 orders. Deliver one first.',
    'معاك 3 طلبات. سلّم واحد الأول.',
  ),
  'error.wrongStep': (
    'This order has changed. Check it and try again.',
    'الطلب اتغير. راجعه وحاول تاني.',
  ),
  'error.link': ('This phone cannot open that.', 'الموبايل ده مش قادر يفتحها.'),
};

/// [key] in [locale], with each `{name}` filled from [args].
String word(String key, String locale, [Map<String, Object> args = const {}]) {
  final pair = words[key];
  assert(pair != null, 'no words for $key');
  if (pair == null) return key;
  var text = locale.startsWith('ar') ? pair.$2 : pair.$1;
  for (final MapEntry(:key, :value) in args.entries) {
    text = text.replaceAll('{$key}', '$value');
  }
  return text;
}

extension WordsX on BuildContext {
  String get lang => Localizations.localeOf(this).languageCode;

  String tr(String key, [Map<String, Object> args = const {}]) =>
      word(key, lang, args);

  String errorWords(RiderError error) => tr('error.${error.name}');
}

extension Words2X on Words2 {
  String on(BuildContext context) => of(context.lang);
}
