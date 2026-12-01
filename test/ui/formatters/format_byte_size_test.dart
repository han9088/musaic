import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/ui/formatters/format_byte_size.dart';

void main() {
  test('formats cache sizes to a readable unit', () {
    expect(formatByteSize(0), '0 B');
    expect(formatByteSize(999), '999 B');
    expect(formatByteSize(1000), '1 KB');
    expect(formatByteSize(27_400_000), '27.4 MB');
    expect(formatByteSize(999_990_000), '1 GB');
    expect(formatByteSize(1_250_000_000), '1.3 GB');
  });
}
