import 'package:flutter_test/flutter_test.dart';
import 'package:advanced_study_planner/main.dart';

void main() {
  testWidgets('setup-required app renders', (tester) async {
    await tester.pumpWidget(const SetupRequiredApp());
    expect(find.byType(SetupRequiredApp), findsOneWidget);
  });
}
