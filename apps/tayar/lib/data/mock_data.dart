import 'package:tayar/data/models.dart';

// Invented shops and people. The phone numbers are all zeros on purpose:
// a tap on Call from a demo must never ring a real person.

const _roastery = Org('o1', Words2('Nile Roastery', 'محمصة النيل'));
const _kitchen = Org('o2', Words2('Zaytoun Kitchen', 'مطبخ زيتون'));
const _bakery = Org('o3', Words2('Crumb Bakery', 'مخبز فتافيت'));

const zamalek = Branch(
  id: 'b1',
  org: _roastery,
  name: Words2('Zamalek', 'الزمالك'),
  address: Words2('26th of July St, Zamalek', 'شارع 26 يوليو، الزمالك'),
  phone: '01000000001',
  at: (lat: 30.0626, lng: 31.2197),
);
const dokki = Branch(
  id: 'b2',
  org: _kitchen,
  name: Words2('Dokki', 'الدقي'),
  address: Words2('Mossadak St, Dokki', 'شارع مصدق، الدقي'),
  phone: '01000000002',
  at: (lat: 30.0385, lng: 31.2101),
);
const mohandessin = Branch(
  id: 'b3',
  org: _bakery,
  name: Words2('Mohandessin', 'المهندسين'),
  address: Words2('Shehab St, Mohandessin', 'شارع شهاب، المهندسين'),
  phone: '01000000003',
  at: (lat: 30.0566, lng: 31.2003),
);

const mockRider = Rider(
  name: Words2('Karim Adel', 'كريم عادل'),
  phone: '01000000000',
  branches: [zamalek, dokki, mohandessin],
);

/// The orders the demo offers, one after the other, then round again.
const List<RiderOrder> mockOffers = [
  RiderOrder(
    id: 't1',
    ref: '',
    source: OrderSource.online,
    branch: zamalek,
    drop: DropOff(
      customer: Words2('Salma Hany', 'سلمى هاني'),
      phone: '01000000011',
      area: Words2('Agouza', 'العجوزة'),
      address: Words2(
        '14 Nile St, floor 3, flat 8',
        '14 شارع النيل، الدور 3، شقة 8',
      ),
      notes: Words2(
        'The bell is broken. Please call.',
        'الجرس مش شغال، اتصل من فضلك.',
      ),
      at: (lat: 30.0561, lng: 31.2112),
    ),
    lines: [
      OrderLine(2, Words2('Flat white', 'فلات وايت')),
      OrderLine(1, Words2('Almond croissant', 'كرواسون لوز')),
    ],
    subtotal: 25500,
    fee: 3000,
    pay: 2400,
    payment: Payment.cash,
    distanceMeters: 2100,
    stage: RideStage.offered,
  ),
  RiderOrder(
    id: 't2',
    ref: '',
    source: OrderSource.phone,
    branch: dokki,
    drop: DropOff(
      customer: Words2('Omar Nabil', 'عمر نبيل'),
      phone: '01000000012',
      area: Words2('Giza Square', 'ميدان الجيزة'),
      address: Words2(
        '5 Murad St, floor 7, flat 71',
        '5 شارع مراد، الدور 7، شقة 71',
      ),
    ),
    lines: [
      OrderLine(1, Words2('Mixed grill for two', 'مشاوي مشكلة لفردين')),
      OrderLine(2, Words2('Tahini salad', 'سلطة طحينة')),
      OrderLine(2, Words2('Baladi bread', 'عيش بلدي')),
    ],
    subtotal: 62000,
    fee: 3500,
    pay: 2800,
    payment: Payment.cash,
    distanceMeters: 3400,
    stage: RideStage.offered,
  ),
  RiderOrder(
    id: 't3',
    ref: '',
    source: OrderSource.online,
    branch: mohandessin,
    drop: DropOff(
      customer: Words2('Nour Sameh', 'نور سامح'),
      phone: '01000000013',
      area: Words2('Dokki', 'الدقي'),
      address: Words2(
        '22 Tahrir St, ground floor',
        '22 شارع التحرير، الدور الأرضي',
      ),
      notes: Words2('Leave it with the doorman.', 'سيبها مع البواب.'),
      at: (lat: 30.0384, lng: 31.2125),
    ),
    lines: [
      OrderLine(1, Words2('Birthday cake, medium', 'تورتة عيد ميلاد، وسط')),
    ],
    subtotal: 48000,
    fee: 2500,
    pay: 2000,
    payment: Payment.card,
    distanceMeters: 2600,
    stage: RideStage.offered,
  ),
];

/// What the rider finished before the demo opens.
List<RiderOrder> mockHistory(DateTime now) {
  RiderOrder past(
    int template,
    String id,
    Duration ago, {
    Payment? payment,
    bool handedIn = false,
    FailReason? failed,
  }) {
    final t = mockOffers[template];
    return RiderOrder(
      id: id,
      ref: id,
      source: t.source,
      branch: t.branch,
      drop: t.drop,
      lines: t.lines,
      subtotal: t.subtotal,
      fee: t.fee,
      payment: payment ?? t.payment,
      distanceMeters: t.distanceMeters,
      pay: t.pay,
      stage: failed == null ? RideStage.delivered : RideStage.returned,
      shopReady: true,
      doneAt: now.subtract(ago),
      failReason: failed,
      handedIn: handedIn,
    );
  }

  return [
    past(1, '1041', const Duration(minutes: 35), payment: Payment.cash),
    past(0, '1038', const Duration(minutes: 80)),
    past(2, '1022', const Duration(days: 1, hours: 1)),
    past(0, '1019', const Duration(days: 1, hours: 2), handedIn: true),
    past(
      1,
      '1015',
      const Duration(days: 1, hours: 4),
      failed: FailReason.noAnswer,
    ),
  ];
}
