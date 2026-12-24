//! The words of Tayar, the riders' phone app (`tayar.*`), looked up by
//! [`crate::i18n`] after its own tables.
//!
//! One voice in each language. English: short and plain, "you" to the rider,
//! "they" for the customer. Arabic as riders write it to each other: أوردر,
//! العميل, never the formal word where people use another. Western digits in
//! both.
//!
//! A phrase with a count carries `{count}` and its forms beside it, as Dawam's
//! do (`i18n.rs`, PLURAL FORMS): `_one` in both languages, `_two`, `_few` and
//! `_many` in Arabic. The key itself is the form for everything else.

/// The words for `key` in one language; `None`: not one of ours.
pub(crate) fn word(arabic: bool, key: &str) -> Option<&'static str> {
    if arabic {
        ar(key)
    } else {
        en(key)
    }
}

fn en(key: &str) -> Option<&'static str> {
    Some(match key {
        "tayar.app" => "Tayar",
        "tayar.by" => "by Madar",
        "tayar.back" => "Back",
        "tayar.close" => "Close",
        "tayar.done" => "Done",
        "tayar.cancel" => "Cancel",
        "tayar.again" => "Try again",
        "tayar.comma" => ", ",

        // ── Connecting the phone ──
        "tayar.scan.title" => "Scan the code on the till",
        "tayar.scan.help" => "Ask the cashier to open your name and tap “Connect their phone”.",
        "tayar.scan.connecting" => "Connecting this phone",
        "tayar.scan.camera" => "Allow the camera to scan the code.",
        "tayar.scan.camera_allow" => "Allow the camera",
        "tayar.scan.camera_blocked" => {
            "The camera is blocked for Tayar. Allow it in the phone settings."
        }
        "tayar.scan.no_camera" => "The camera does not open on this phone.",
        "tayar.scan.paste" => "Camera not working?",
        "tayar.scan.paste_title" => "Paste the link",
        "tayar.scan.paste_help" => {
            "Scan the code with the phone's own camera, copy the link, and paste it here."
        }
        "tayar.scan.link" => "The link",
        "tayar.scan.connect" => "Connect",
        "tayar.scan.demo" => "Try it without a shop",
        "tayar.ended" => {
            "This phone is not connected to the shop any more. Scan the code to connect it again."
        }
        "tayar.untold" => {
            "This phone is disconnected, but the shop does not know it yet. Ask the cashier to disconnect it too."
        }
        "tayar.demo.on" => "Demo. The orders and the people are made up.",
        "tayar.demo.tag" => "Demo",
        "tayar.demo.leave" => "Leave the demo",

        // ── The list ──
        "tayar.orders.title" => "Orders",
        "tayar.orders.count" => "{count} orders",
        "tayar.orders.count_one" => "{count} order",
        "tayar.orders.none" => "No orders with you",
        "tayar.orders.none_help" => "When the cashier sends one with you, it shows here.",
        "tayar.orders.all_done" => "All done",
        "tayar.orders.said" => "Done",
        "tayar.orders.to_bring" => "Bring back",
        "tayar.orders.no_signal_yet" => "No signal. Your orders show when it is back.",
        "tayar.orders.unsent" => "{count} not sent yet. Open Tayar when there is signal.",
        "tayar.orders.unsent_one" => "{count} not sent yet. Open Tayar when there is signal.",

        // ── The line over a list that may be old ──
        "tayar.list.as_of" => "This is the list as of {time}.",
        "tayar.list.no_signal" => "No signal.",
        "tayar.list.no_answer" => "Madar is not answering.",
        "tayar.list.full" => "This phone is full. Keep Tayar open until everything is sent.",

        // ── Cash nobody will ask for ──
        "tayar.took.cancelled" => {
            "You took {amount} for {number}, and the shop cancelled it. Give it to the cashier."
        }
        "tayar.took.delivered" => {
            "You delivered {number}, and the shop cancelled it. Tell the cashier."
        }
        "tayar.took.waits" => "You took {amount} for {number}. The shop does not know yet.",
        "tayar.took.gone" => {
            "You took {amount} for {number}, and it is not on your list any more. Give it to the cashier."
        }
        "tayar.took.paid" => {
            "You took {amount} for {number}, and the shop says it was already paid. Tell the cashier."
        }
        "tayar.newer" => "There is a newer Tayar. Tap to get it.",

        // ── What changed, while the app is open ──
        "tayar.news.new" => "New order: {number}",
        "tayar.news.new_n" => "{count} new orders",
        "tayar.news.new_n_one" => "{count} new order",

        // ── One order ──
        "tayar.order.collect" => "Collect",
        "tayar.order.paid" => "Paid",
        "tayar.order.take_nothing" => "Paid. Take nothing.",
        "tayar.order.customer_said" => "Customer said {method}",
        "tayar.order.no_address" => "No address. Call the customer.",
        "tayar.order.floor" => "floor {number}",
        "tayar.order.flat" => "flat {number}",
        "tayar.order.unit" => "no. {number}",
        "tayar.order.bag" => "In the bag",
        "tayar.order.left" => "Left the shop {time}",
        "tayar.order.call" => "Call",
        "tayar.order.whatsapp" => "WhatsApp",
        "tayar.order.directions" => "Directions",
        "tayar.order.ask_location" => "Ask for the location on WhatsApp",
        "tayar.order.ask_location_short" => "Ask for the location",
        "tayar.order.delivered" => "Delivered",
        "tayar.order.not_delivered" => "Not delivered",
        "tayar.order.cancelled" => "Cancelled",
        "tayar.order.bring_back" => "Bring it back to the shop.",
        "tayar.order.not_sent" => "Not sent yet",
        "tayar.order.nothing" => "Take nothing",
        "tayar.order.still" => "Still with you",
        "tayar.order.open" => "Open the order",
        "tayar.order.hidden" => "The customer is not shown any more. Ask the shop.",

        // ── At the door ──
        "tayar.door.how_paid" => "How did they pay?",
        "tayar.door.part" => "Part in cash",
        "tayar.door.part_how" => "How much in cash?",
        "tayar.door.part_rest" => "The rest by {method}: {amount}",
        "tayar.door.shop_checks" => "The shop checks that it arrived.",
        "tayar.door.nothing" => "Nothing to take. Hand it over.",
        "tayar.door.why" => "What happened?",
        "tayar.door.no_answer" => "No answer",
        "tayar.door.refused" => "They refused it",
        "tayar.door.wrong_address" => "Wrong address",
        "tayar.door.other" => "Something else",
        "tayar.door.change" => "Change",
        "tayar.door.undo" => "Undo",
        "tayar.door.until" => "You can change it until the cashier takes the cash.",
        "tayar.door.as_said" => "What the customer said",
        "tayar.door.else_paid" => "Paid another way",
        "tayar.door.else_why" => "Another reason",
        "tayar.door.still" => "I still have it",
        "tayar.door.kept" => "Kept on this phone. Open Tayar when there is signal to send it.",

        // ── The cash ──
        "tayar.cash.title" => "Cash",
        "tayar.cash.bring" => "Bring the cashier",
        "tayar.cash.none" => "No cash to bring",
        "tayar.cash.still" => "Still to collect",
        "tayar.cash.still_line" => "{amount} still to collect",
        "tayar.cash.none_help" => "What you collect shows here until the cashier takes it.",
        "tayar.cash.part" => "Cash, the rest by {method}",
        "tayar.cash.not_cash" => "Not cash",
        "tayar.cash.paid" => "Paid before it left",
        "tayar.cash.counts" => "Handed in today",
        "tayar.cash.took" => "{name} took {amount}",
        "tayar.cash.owes" => "{amount} short. You owe it.",
        "tayar.cash.pay" => "{amount} kept as your pay.",
        "tayar.cash.done_today" => "{count} orders delivered today",
        "tayar.cash.done_today_one" => "{count} order delivered today",

        // ── Settings ──
        "tayar.settings.call_shop" => "Call the shop",
        "tayar.settings.language" => "Language",
        "tayar.settings.look" => "Appearance",
        "tayar.settings.light" => "Light",
        "tayar.settings.dark" => "Dark",
        "tayar.settings.system" => "Auto",
        "tayar.settings.rings" => "Notifications",
        "tayar.settings.rings_on" => "The phone rings when your orders change.",
        "tayar.settings.rings_off" => "Off. The phone stays silent when your orders change.",
        "tayar.settings.rings_none" => {
            "This phone cannot ring for an order. Open Tayar to see new ones."
        }
        "tayar.settings.privacy" => "Privacy",
        "tayar.settings.version" => "Version {version}",
        "tayar.settings.leave" => "Disconnect this phone",
        "tayar.settings.leave_title" => "Disconnect this phone?",
        "tayar.settings.leave_body" => {
            "Your orders leave this phone. To connect it again, scan the code on the till."
        }
        "tayar.settings.leave_unsent" => {
            "What you said about {count} orders has not reached the shop, and will be lost."
        }
        "tayar.settings.leave_unsent_one" => {
            "What you said about {count} order has not reached the shop, and will be lost."
        }
        "tayar.settings.leave_yes" => "Disconnect",

        // ── Notifications ──
        "tayar.push.title" => "Know when your orders change",
        "tayar.push.body" => "The phone rings when an order is added, cancelled or already paid.",
        "tayar.push.allow" => "Allow notifications",
        "tayar.push.open" => "Open",

        // ── The map ──
        "tayar.map.open" => "Open the map",
        "tayar.map.follow" => "Follow me",
        "tayar.map.whole" => "The whole way",
        "tayar.map.google" => "Open Google Maps",
        "tayar.map.arrived" => "You have arrived",
        "tayar.map.road_ends" => {
            "The road on the map ends here. The address is {distance} further."
        }
        "tayar.map.back" => "Back to the order",
        "tayar.map.finding_you" => "Finding where you are",
        "tayar.map.finding_road" => "Finding the road",
        "tayar.map.no_road" => "No road found. Trying again.",
        "tayar.map.no_signal" => "No signal. The road shows when it is back.",
        "tayar.map.location_why" => {
            "Only while the map is open. The shop does not see where you are."
        }
        "tayar.map.location_off" => {
            "Location is off on this phone. Turn it on to see where you are."
        }
        "tayar.map.turn_on" => "Turn on location",
        "tayar.map.denied" => "Tayar cannot see where you are.",
        "tayar.map.allow" => "Allow location",
        "tayar.map.blocked" => "Location is blocked for Tayar. Allow it in the phone settings.",
        "tayar.map.settings" => "Open settings",
        "tayar.map.rough" => "Tayar only sees the area you are in. Turn on precise location.",
        "tayar.map.no_fix" => "No GPS here. Try out in the open.",
        "tayar.map.none" => "The map is not on this phone yet.",
        "tayar.map.get" => "Get the map",
        "tayar.map.getting" => "Getting the map",
        "tayar.map.outside" => "This address is outside the shop's map.",
        "tayar.map.no_point" => "This order has no place on the map.",
        "tayar.map.gone" => "This order is not with you any more.",
        "tayar.unit.m" => "{n} m",
        "tayar.unit.km" => "{n} km",

        // ── Refusals ──
        "tayar.err.code_old" => {
            "This code is too old, or was used already. Ask the cashier to show it again."
        }
        "tayar.err.not_a_code" => "This is not a rider's code. Scan the one on the till.",
        "tayar.err.no_signal" => "No signal. Try again.",
        "tayar.err.no_answer" => "Madar did not answer. Try again in a minute.",
        "tayar.err.shop_off" => "Tayar is off for this shop now. Ask the cashier.",
        "tayar.err.gone" => "This order is not with you any more.",
        "tayar.err.cancelled" => "The shop cancelled this order. Bring it back.",
        "tayar.err.how_paid" => "Pick how they paid.",
        "tayar.err.part" => "Type more than 0 and less than {total}.",
        "tayar.err.no_road" => "No road found to this address.",
        "tayar.err.map" => "The map did not come down. Try again.",
        "tayar.err.old_app" => "This Tayar is too old. Get the new one.",
        "tayar.err.too_many" => "Too many tries. Wait a minute.",
        "tayar.err.not_connected" => "Scan the code on the till first.",
        "tayar.err.cannot_open" => "This phone cannot open that.",
        "tayar.err.generic" => "That did not work. Try again.",

        // ── A payment method the shop gave no words for ──
        "tayar.method.cash" => "Cash",
        "tayar.method.card" => "Card",

        // ── WhatsApp, to the customer ──
        "tayar.msg.hi" => "Hello {name}, this is {rider} from {shop} with your order {number}.",
        "tayar.msg.hi_plain" => "Hello, this is {rider} from {shop} with your order {number}.",
        "tayar.msg.hello" => "I am on my way to you.",
        "tayar.msg.location" => "Please send me your location here.",
        _ => return None,
    })
}

fn ar(key: &str) -> Option<&'static str> {
    Some(match key {
        "tayar.app" => "طيار",
        "tayar.by" => "من مدار",
        "tayar.back" => "رجوع",
        "tayar.close" => "اقفل",
        "tayar.done" => "تمام",
        "tayar.cancel" => "إلغاء",
        "tayar.again" => "جرّب تاني",
        "tayar.comma" => "، ",

        // ── Connecting the phone ──
        "tayar.scan.title" => "صوّر الكود اللي على شاشة الكاشير",
        "tayar.scan.help" => "قول للكاشير يفتح اسمك ويدوس «ربط هاتف المندوب».",
        "tayar.scan.connecting" => "بنوصّل الموبايل",
        "tayar.scan.camera" => "اسمح بالكاميرا عشان تصوّر الكود.",
        "tayar.scan.camera_allow" => "اسمح بالكاميرا",
        "tayar.scan.camera_blocked" => {
            "الكاميرا ممنوعة على تطبيق طيار. اسمح بيها من إعدادات الموبايل."
        }
        "tayar.scan.no_camera" => "الكاميرا مش بتفتح على الموبايل ده.",
        "tayar.scan.paste" => "الكاميرا مش شغالة؟",
        "tayar.scan.paste_title" => "الصق اللينك",
        "tayar.scan.paste_help" => "صوّر الكود بكاميرا الموبايل نفسها، انسخ اللينك، والصقه هنا.",
        "tayar.scan.link" => "اللينك",
        "tayar.scan.connect" => "وصّل الموبايل",
        "tayar.scan.demo" => "جرّبه من غير محل",
        "tayar.ended" => "الموبايل ده مبقاش متوصّل بالمحل. صوّر الكود عشان توصّله تاني.",
        "tayar.untold" => "الموبايل اتفصل، بس المحل لسه مايعرفش. قول للكاشير يفصله من عنده كمان.",
        "tayar.demo.on" => "تجربة. الأوردرات والناس مش حقيقيين.",
        "tayar.demo.tag" => "تجربة",
        "tayar.demo.leave" => "اخرج من التجربة",

        // ── The list ──
        "tayar.orders.title" => "الأوردرات",
        "tayar.orders.count" => "{count} أوردر",
        "tayar.orders.count_one" => "أوردر واحد",
        "tayar.orders.count_two" => "أوردرين",
        "tayar.orders.count_few" => "{count} أوردرات",
        "tayar.orders.count_many" => "{count} أوردر",
        "tayar.orders.none" => "مفيش أوردرات معاك",
        "tayar.orders.none_help" => "أول ما الكاشير يبعت معاك أوردر هيظهر هنا.",
        "tayar.orders.all_done" => "خلصت كله",
        "tayar.orders.said" => "خلصت",
        "tayar.orders.to_bring" => "يرجع المحل",
        "tayar.orders.no_signal_yet" => "مفيش شبكة. أوردراتك هتظهر لما ترجع.",
        "tayar.orders.unsent" => {
            "اللي قلته عن {count} أوردر لسه ماوصلش للمحل. افتح تطبيق طيار لما الشبكة ترجع."
        }
        "tayar.orders.unsent_one" => {
            "اللي قلته عن أوردر واحد لسه ماوصلش للمحل. افتح تطبيق طيار لما الشبكة ترجع."
        }
        "tayar.orders.unsent_two" => {
            "اللي قلته عن أوردرين لسه ماوصلش للمحل. افتح تطبيق طيار لما الشبكة ترجع."
        }
        "tayar.orders.unsent_few" => {
            "اللي قلته عن {count} أوردرات لسه ماوصلش للمحل. افتح تطبيق طيار لما الشبكة ترجع."
        }
        "tayar.orders.unsent_many" => {
            "اللي قلته عن {count} أوردر لسه ماوصلش للمحل. افتح تطبيق طيار لما الشبكة ترجع."
        }

        // ── The line over a list that may be old ──
        "tayar.list.as_of" => "دي الأوردرات لحد الساعة {time}.",
        "tayar.list.no_signal" => "مفيش شبكة.",
        "tayar.list.no_answer" => "مدار مش بيرد.",
        "tayar.list.full" => "الموبايل مليان. سيب تطبيق طيار مفتوح لحد ما كله يتبعت.",

        // ── Cash nobody will ask for ──
        "tayar.took.cancelled" => "إنت خدت {amount} في {number}، والمحل لغاه. ادّي الفلوس للكاشير.",
        "tayar.took.delivered" => "إنت سلّمت {number}، والمحل لغاه. قول للكاشير.",
        "tayar.took.waits" => "إنت خدت {amount} في {number}، والمحل لسه مايعرفش.",
        "tayar.took.gone" => {
            "إنت خدت {amount} في {number}، ومبقاش في القايمة عندك. ادّي الفلوس للكاشير."
        }
        "tayar.took.paid" => {
            "إنت خدت {amount} في {number}، والمحل بيقول إنه كان مدفوع. قول للكاشير."
        }
        "tayar.newer" => "في نسخة أجدد من تطبيق طيار. دوس عشان تنزّلها.",

        // ── What changed, while the app is open ──
        "tayar.news.new" => "أوردر جديد: {number}",
        "tayar.news.new_n" => "{count} أوردر جديد",
        "tayar.news.new_n_one" => "أوردر جديد",
        "tayar.news.new_n_two" => "أوردرين جداد",
        "tayar.news.new_n_few" => "{count} أوردرات جديدة",
        "tayar.news.new_n_many" => "{count} أوردر جديد",

        // ── One order ──
        "tayar.order.collect" => "حصّل",
        "tayar.order.paid" => "مدفوع",
        "tayar.order.take_nothing" => "مدفوع. ماتاخدش فلوس.",
        "tayar.order.customer_said" => "العميل قال {method}",
        "tayar.order.no_address" => "مفيش عنوان. اتصل بالعميل.",
        "tayar.order.floor" => "الدور {number}",
        "tayar.order.flat" => "شقة {number}",
        "tayar.order.unit" => "رقم {number}",
        "tayar.order.bag" => "الأوردر فيه",
        "tayar.order.left" => "طلع من المحل {time}",
        "tayar.order.call" => "اتصل",
        "tayar.order.whatsapp" => "واتساب",
        "tayar.order.directions" => "الطريق",
        "tayar.order.ask_location" => "اطلب اللوكيشن على واتساب",
        "tayar.order.ask_location_short" => "اطلب اللوكيشن",
        "tayar.order.delivered" => "سلّمته",
        "tayar.order.not_delivered" => "ماسلّمتوش",
        "tayar.order.cancelled" => "اتلغى",
        "tayar.order.bring_back" => "رجّعه المحل.",
        "tayar.order.not_sent" => "لسه ماتبعتش",
        "tayar.order.nothing" => "ماتاخدش فلوس",
        "tayar.order.still" => "لسه معاك",
        "tayar.order.open" => "افتح الأوردر",
        "tayar.order.hidden" => "بيانات العميل مبقتش ظاهرة. اسأل المحل.",

        // ── At the door ──
        "tayar.door.how_paid" => "العميل دفع إزاي؟",
        "tayar.door.part" => "جزء كاش",
        "tayar.door.part_how" => "كام كاش؟",
        "tayar.door.part_rest" => "الباقي {method}: {amount}",
        "tayar.door.shop_checks" => "المحل هيتأكد إنه وصل.",
        "tayar.door.nothing" => "مفيش فلوس تاخدها. سلّمه وبس.",
        "tayar.door.why" => "إيه اللي حصل؟",
        "tayar.door.no_answer" => "العميل مابيردش",
        "tayar.door.refused" => "العميل رفض الأوردر",
        "tayar.door.wrong_address" => "العنوان غلط",
        "tayar.door.other" => "سبب تاني",
        "tayar.door.change" => "غيّر",
        "tayar.door.undo" => "تراجع",
        "tayar.door.until" => "تقدر تغيّرها لحد ما الكاشير يستلم الكاش.",
        "tayar.door.as_said" => "زي ما العميل قال",
        "tayar.door.else_paid" => "اتدفع بطريقة تانية",
        "tayar.door.else_why" => "مش ده السبب",
        "tayar.door.still" => "لسه معايا",
        "tayar.door.kept" => "محفوظ على الموبايل. افتح تطبيق طيار لما الشبكة ترجع عشان يتبعت.",

        // ── The cash ──
        "tayar.cash.title" => "الكاش",
        "tayar.cash.bring" => "سلّم للكاشير",
        "tayar.cash.none" => "مفيش كاش تسلّمه",
        "tayar.cash.still" => "لسه هتحصّل",
        "tayar.cash.still_line" => "لسه هتحصّل {amount}",
        "tayar.cash.none_help" => "اللي هتحصّله هيظهر هنا لحد ما الكاشير يستلمه.",
        "tayar.cash.part" => "كاش، والباقي {method}",
        "tayar.cash.not_cash" => "مش كاش",
        "tayar.cash.paid" => "مدفوع قبل ما يطلع",
        "tayar.cash.counts" => "سلّمته النهارده",
        "tayar.cash.took" => "سلّمت {amount} لـ {name}",
        "tayar.cash.owes" => "ناقص {amount} عليك.",
        "tayar.cash.pay" => "{amount} أجرتك.",
        "tayar.cash.done_today" => "{count} أوردر اتسلّموا النهارده",
        "tayar.cash.done_today_one" => "أوردر واحد اتسلّم النهارده",
        "tayar.cash.done_today_two" => "أوردرين اتسلّموا النهارده",
        "tayar.cash.done_today_few" => "{count} أوردرات اتسلّموا النهارده",
        "tayar.cash.done_today_many" => "{count} أوردر اتسلّموا النهارده",

        // ── Settings ──
        "tayar.settings.call_shop" => "اتصل بالمحل",
        "tayar.settings.language" => "اللغة",
        "tayar.settings.look" => "الشكل",
        "tayar.settings.light" => "فاتح",
        "tayar.settings.dark" => "غامق",
        "tayar.settings.system" => "تلقائي",
        "tayar.settings.rings" => "الإشعارات",
        "tayar.settings.rings_on" => "الموبايل بيرن لما أوردراتك تتغيّر.",
        "tayar.settings.rings_off" => "مقفولة. الموبايل مش هيرن لما أوردراتك تتغيّر.",
        "tayar.settings.rings_none" => {
            "الموبايل ده مش هيرن للأوردرات. افتح تطبيق طيار عشان تشوف الجديد."
        }
        "tayar.settings.privacy" => "الخصوصية",
        "tayar.settings.version" => "نسخة {version}",
        "tayar.settings.leave" => "افصل الموبايل ده",
        "tayar.settings.leave_title" => "تفصل الموبايل ده؟",
        "tayar.settings.leave_body" => {
            "أوردراتك هتتمسح من الموبايل. عشان توصّله تاني صوّر الكود من عند الكاشير."
        }
        "tayar.settings.leave_unsent" => {
            "اللي قلته عن {count} أوردر لسه ماوصلش للمحل. لو فصلت مش هيوصل."
        }
        "tayar.settings.leave_unsent_one" => {
            "اللي قلته عن أوردر واحد لسه ماوصلش للمحل. لو فصلت مش هيوصل."
        }
        "tayar.settings.leave_unsent_two" => {
            "اللي قلته عن أوردرين لسه ماوصلش للمحل. لو فصلت مش هيوصل."
        }
        "tayar.settings.leave_unsent_few" => {
            "اللي قلته عن {count} أوردرات لسه ماوصلش للمحل. لو فصلت مش هيوصل."
        }
        "tayar.settings.leave_unsent_many" => {
            "اللي قلته عن {count} أوردر لسه ماوصلش للمحل. لو فصلت مش هيوصل."
        }
        "tayar.settings.leave_yes" => "افصل",

        // ── Notifications ──
        "tayar.push.title" => "اعرف أول ما أوردراتك تتغيّر",
        "tayar.push.body" => "الموبايل هيرن لو أوردر اتضاف أو اتلغى أو اتدفع.",
        "tayar.push.allow" => "اسمح بالإشعارات",
        "tayar.push.open" => "افتح",

        // ── The map ──
        "tayar.map.open" => "افتح الخريطة",
        "tayar.map.follow" => "تابع مكاني",
        "tayar.map.whole" => "الطريق كله",
        "tayar.map.google" => "افتح جوجل ماب",
        "tayar.map.arrived" => "وصلت",
        "tayar.map.road_ends" => "الطريق اللي على الخريطة خلص هنا. العنوان لسه قدامه {distance}.",
        "tayar.map.back" => "ارجع للأوردر",
        "tayar.map.finding_you" => "بنشوف إنت فين",
        "tayar.map.finding_road" => "بنشوف الطريق",
        "tayar.map.no_road" => "مش لاقيين طريق. بنجرّب تاني.",
        "tayar.map.no_signal" => "مفيش شبكة. الطريق هيظهر لما ترجع.",
        "tayar.map.location_why" => "وإنت فاتح الخريطة بس. المحل مابيشوفش إنت فين.",
        "tayar.map.location_off" => "الموقع مقفول على الموبايل. افتحه عشان تشوف إنت فين.",
        "tayar.map.turn_on" => "افتح الموقع",
        "tayar.map.denied" => "التطبيق مش عارف إنت فين.",
        "tayar.map.allow" => "اسمح بالموقع",
        "tayar.map.blocked" => "الموقع ممنوع على تطبيق طيار. اسمح بيه من إعدادات الموبايل.",
        "tayar.map.settings" => "افتح الإعدادات",
        "tayar.map.rough" => "التطبيق شايف المنطقة بس. شغّل الموقع الدقيق.",
        "tayar.map.no_fix" => "مفيش GPS هنا. جرّب في مكان مكشوف.",
        "tayar.map.none" => "الخريطة لسه مش على الموبايل.",
        "tayar.map.get" => "نزّل الخريطة",
        "tayar.map.getting" => "بننزّل الخريطة",
        "tayar.map.outside" => "العنوان ده بره خريطة المحل.",
        "tayar.map.no_point" => "الأوردر ده مالوش مكان على الخريطة.",
        "tayar.map.gone" => "الأوردر ده مبقاش معاك.",
        "tayar.unit.m" => "{n} م",
        "tayar.unit.km" => "{n} كم",

        // ── Refusals ──
        "tayar.err.code_old" => "الكود ده قديم أو اتستخدم قبل كده. قول للكاشير يعرضه تاني.",
        "tayar.err.not_a_code" => "ده مش كود المندوبين. صوّر الكود اللي على شاشة الكاشير.",
        "tayar.err.no_signal" => "مفيش شبكة. جرّب تاني.",
        "tayar.err.no_answer" => "مدار مردّش. جرّب تاني كمان دقيقة.",
        "tayar.err.shop_off" => "تطبيق طيار مقفول للمحل ده دلوقتي. اسأل الكاشير.",
        "tayar.err.gone" => "الأوردر ده مبقاش معاك.",
        "tayar.err.cancelled" => "المحل لغى الأوردر ده. رجّعه.",
        "tayar.err.how_paid" => "اختار العميل دفع إزاي.",
        "tayar.err.part" => "اكتب مبلغ أكتر من 0 وأقل من {total}.",
        "tayar.err.no_road" => "مش لاقيين طريق للعنوان ده.",
        "tayar.err.map" => "الخريطة مانزلتش. جرّب تاني.",
        "tayar.err.old_app" => "نسخة التطبيق دي قديمة. نزّل الجديدة.",
        "tayar.err.too_many" => "محاولات كتير. استنى دقيقة.",
        "tayar.err.not_connected" => "صوّر الكود من عند الكاشير الأول.",
        "tayar.err.cannot_open" => "الموبايل ده مش عارف يفتحها.",
        "tayar.err.generic" => "مانفعش. جرّب تاني.",

        // ── A payment method the shop gave no words for ──
        "tayar.method.cash" => "كاش",
        "tayar.method.card" => "كارت",

        // ── WhatsApp, to the customer ──
        "tayar.msg.hi" => "أهلاً {name}، أنا {rider} من {shop} ومعايا أوردر حضرتك {number}.",
        "tayar.msg.hi_plain" => "أهلاً بحضرتك، أنا {rider} من {shop} ومعايا أوردر حضرتك {number}.",
        "tayar.msg.hello" => "أنا في الطريق.",
        "tayar.msg.location" => "ممكن لوكيشن حضرتك هنا؟",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::{BTreeMap, BTreeSet};

    /// Every arm of one table, in order, as the source writes it.
    fn keys(of: &str) -> Vec<&'static str> {
        let src = include_str!("i18n_tayar.rs");
        let from = src.find(&format!("\nfn {of}(key")).expect("the table");
        let body = &src[from + 1..];
        let end = body.find("_ => return None").expect("its end");
        body[..end]
            .lines()
            .filter_map(|l| l.trim_start().strip_prefix('"')?.split_once("\" =>"))
            .map(|(key, _)| key)
            .collect()
    }

    /// `{name}` and the like, each once.
    fn blanks(words: &str) -> BTreeSet<&str> {
        words
            .split('{')
            .skip(1)
            .filter_map(|p| p.split_once('}').map(|(b, _)| b))
            .collect()
    }

    const FORMS: [&str; 4] = ["_one", "_two", "_few", "_many"];

    fn base_of(key: &str) -> Option<&str> {
        FORMS.iter().find_map(|f| key.strip_suffix(f))
    }

    #[test]
    fn both_languages_have_the_same_words() {
        let (en_keys, ar_keys) = (keys("en"), keys("ar"));
        assert!(en_keys.len() > 100, "read only {} keys", en_keys.len());
        for list in [&en_keys, &ar_keys] {
            let mut seen = BTreeSet::new();
            for k in list {
                assert!(seen.insert(k), "{k} is there twice: the second never shows");
                assert!(k.starts_with("tayar."), "{k}");
            }
        }
        let (en_set, ar_set): (BTreeSet<_>, BTreeSet<_>) =
            (en_keys.into_iter().collect(), ar_keys.into_iter().collect());
        let missing: Vec<_> = en_set.difference(&ar_set).collect();
        assert!(missing.is_empty(), "no Arabic for {missing:?}");
        // Arabic has forms English has not; nothing else is its own.
        let extra: Vec<_> = ar_set
            .difference(&en_set)
            .filter(|k| base_of(k).is_none_or(|b| !en_set.contains(b)))
            .collect();
        assert!(extra.is_empty(), "no English for {extra:?}");
    }

    #[test]
    fn both_languages_leave_the_same_blanks() {
        for k in keys("en") {
            let (e, a) = (en(k).unwrap(), ar(k).unwrap());
            let (mut e, mut a) = (blanks(e), blanks(a));
            // "One order" may be said without the figure.
            if base_of(k).is_some() {
                e.remove("count");
                a.remove("count");
            }
            assert_eq!(e, a, "{k}");
        }
    }

    #[test]
    fn a_count_has_every_form_in_arabic() {
        let mut counted = 0;
        for k in keys("en") {
            if !blanks(en(k).unwrap()).contains("count") {
                continue;
            }
            let base = base_of(k).unwrap_or(k);
            assert!(en(&format!("{base}_one")).is_some(), "{base}_one");
            for f in FORMS {
                let form = format!("{base}{f}");
                let words = ar(&form).unwrap_or_else(|| panic!("no {form}"));
                // Two are said by the word itself, three with the figure.
                let figure = words.contains("{count}");
                assert_eq!(figure, matches!(f, "_few" | "_many"), "{form}: {words}");
            }
            counted += 1;
        }
        assert!(counted >= 8, "found {counted}");
    }

    #[test]
    fn arabic_is_arabic_and_the_figures_are_western() {
        for k in keys("ar") {
            let words = ar(k).unwrap();
            let arabic = |c: char| ('\u{0600}'..='\u{06FF}').contains(&c);
            assert!(words.chars().any(arabic), "{k}: {words}");
            assert!(
                !words
                    .chars()
                    .any(|c| ('\u{0660}'..='\u{0669}').contains(&c)),
                "{k}: Western digits in both languages"
            );
        }
        for k in keys("en") {
            let words = en(k).unwrap();
            assert!(!words.contains('\u{2014}'), "{k}: no long dash");
            let said = format!(" {} ", words.to_lowercase());
            for his in [" he ", " his ", " him "] {
                assert!(!said.contains(his), "{k}: a rider is \"you\" or \"they\"");
            }
        }
    }

    /// The codes the wire carries, each with its words in both languages.
    #[test]
    fn every_reason_at_the_door_has_words() {
        for reason in madar_delivery::door::REASONS {
            let key = format!("tayar.door.{reason}");
            assert!(en(&key).is_some() && ar(&key).is_some(), "{key}");
        }
    }

    /// Riders say أوردر and العميل; the till's formal words are the till's. The
    /// one exception quotes the button the cashier sees.
    #[test]
    fn one_voice_in_arabic() {
        for k in keys("ar").into_iter().filter(|k| *k != "tayar.scan.help") {
            for formal in ["طلب", "الزبون", "نقد", "هاتف", "الجوال", "يُرجى"]
            {
                let words = ar(k).unwrap();
                // "اطلب" asks for something, it does not name an order.
                let words = words.replace("اطلب", "");
                assert!(!words.contains(formal), "{k}: {formal} in \"{words}\"");
            }
        }
    }

    /// The button the scan screen tells the rider to ask for is the one the
    /// till has, in each language.
    #[test]
    fn the_scan_screen_names_the_tills_own_button() {
        for lang in ["en", "ar"] {
            let button = crate::i18n::tr(lang, "riders.show_code");
            let help = crate::i18n::tr(lang, "tayar.scan.help");
            assert!(help.contains(&button), "{lang}: {help} / {button}");
        }
    }

    #[test]
    fn the_app_finds_them_beside_the_big_tables() {
        use crate::i18n::{tr, tr_count};
        assert_eq!(tr("ar-EG", "tayar.orders.title"), "الأوردرات");
        assert_eq!(tr("fr", "tayar.orders.title"), "Orders");
        assert_eq!(tr("ar", "tayar.no.such"), "tayar.no.such");
        let said: BTreeMap<i64, String> = [0, 1, 2, 3, 11, 100]
            .into_iter()
            .map(|n| {
                let words = tr_count("ar", "tayar.orders.count", n);
                (n, words.replace("{count}", &n.to_string()))
            })
            .collect();
        assert_eq!(said[&1], "أوردر واحد");
        assert_eq!(said[&2], "أوردرين");
        assert_eq!(said[&3], "3 أوردرات");
        assert_eq!(said[&11], "11 أوردر");
        assert_eq!(said[&100], "100 أوردر");
        assert_eq!(said[&0], "0 أوردر");
        assert_eq!(tr_count("en", "tayar.orders.count", 1), "{count} order");
        assert_eq!(tr_count("en", "tayar.orders.count", 2), "{count} orders");
    }
}
