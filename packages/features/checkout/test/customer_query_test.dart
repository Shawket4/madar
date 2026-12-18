// TILL-U6: "Add new" from a search fills the phone when the search was a
// number — typed in ASCII digits or in Arabic-Indic / Persian ones (an Arabic
// keyboard's number row). Arabic digits used to land in the Name field.

import 'package:feature_checkout/src/customer_sheet.dart'
    show newCustomerFromQuery;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a number typed in Arabic-Indic digits is a phone', () {
    final q = newCustomerFromQuery('٠١٠٠١٢٣٤٥٦٧');
    expect(q.phone, '01001234567');
    expect(q.name, '');
  });

  test('Persian digits and mixed scripts are a phone too', () {
    expect(newCustomerFromQuery('۰۱۰۰ 123 ۴۵۶۷').phone, '0100 123 4567');
  });

  test('ASCII digits still go to the phone, as before', () {
    final q = newCustomerFromQuery(' +20 100 123 4567 ');
    expect(q.phone, '+20 100 123 4567');
    expect(q.name, '');
  });

  test('a name, Arabic or not, goes to the name', () {
    expect(newCustomerFromQuery('منى عادل').name, 'منى عادل');
    expect(newCustomerFromQuery('منى عادل').phone, '');
    expect(newCustomerFromQuery('Mona 2').name, 'Mona 2');
    expect(newCustomerFromQuery('').name, '');
  });
}
