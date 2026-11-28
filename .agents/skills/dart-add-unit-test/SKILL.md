---
name: dart-add-unit-test
description: Write and organize Dart unit tests and Flutter widget tests. Use when adding logic, fixing bugs, testing asynchronous behavior, or validating TV navigation and playback.
metadata:
  model: models/gemini-3.1-pro-preview
  last_modified: Mon, 03 Aug 2026 21:51:24 GMT
---
# Testing Dart and Flutter Applications

## Contents
- [Structuring Test Files](#structuring-test-files)
- [Writing Tests](#writing-tests)
- [Executing Tests](#executing-tests)
- [Test Implementation Workflow](#test-implementation-workflow)
- [Examples](#examples)

## Structuring Test Files
Organize test files to mirror the `lib` directory structure to maintain predictability.

* Place all test code within the `test` directory at the root of the package.
* Append `_test.dart` to the end of all test file names (e.g., `lib/src/utils.dart` should be tested in `test/src/utils_test.dart`).
* If writing integration tests, place them in an `integration_test` directory at the root of the package.

## Repository-Specific Testing

* Prefer existing fakes and controlled adapters in `test/support/`; do not add
  Mockito or code generation unless the task specifically needs them.
* `testWidgets` runs under FakeAsync. Advance timers with `tester.pump(duration)`;
  use `runAsync` only for real asynchronous work, not to make fake timers pass.
* Synchronize concurrency tests on observable gates, completers, or events.
  Avoid fixed sleeps as proof that another operation reached a particular state.
* Database work started without awaiting it must tolerate teardown closing the
  database. Await owned work where the production contract allows it.
* Run separate Flutter test processes serially on Windows: concurrent invocations
  can collide while copying `build/native_assets/windows/sqlite3.dll`.
* For platform flags, imports, or layer changes, run
  `flutter test test/architecture/architecture_rules_test.dart` early.
* Run the import benchmark with `flutter test test/benchmark/import_benchmark.dart`,
  not `dart run`. See the [validation guide](../../../README.md#validation).
* Test keyboard/remote focus and Back for interactive TV changes. Mock tests do
  not prove hardware behavior.

## Writing Tests
Utilize `package:test` as the standard testing library for Dart applications.

* Import `package:test/test.dart` (or `package:flutter_test/flutter_test.dart` for Flutter).
* Group related tests using the `group()` function to provide shared context.
* Define individual test cases using the `test()` function.
* Validate outcomes using the `expect()` function alongside matchers (e.g., `equals()`, `isTrue`, `throwsA()`).
* Write asynchronous tests using standard `async`/`await` syntax. The test runner automatically waits for the `Future` to complete.
* Manage test setup and teardown using `setUp()` and `tearDown()` callbacks.
* Inject existing fakes or small purpose-built test doubles for dependencies.

## Executing Tests
Select the appropriate test runner based on the project type and test location.

* If working on a pure Dart project, execute tests using the `dart test` command.
* If working on a Flutter project, execute tests using the `flutter test` command.
* If running integration tests, explicitly specify the directory path, as the default runner ignores it: `dart test integration_test` or `flutter test integration_test`.

## Test Implementation Workflow

Follow this sequential workflow when implementing new test suites. Copy the checklist to track your progress.

### Task Progress
- [ ] 1. Create the test file in the `test/` directory, ensuring the `_test.dart` suffix.
- [ ] 2. Import `package:test/test.dart` and the target library.
- [ ] 3. Define a `main()` function.
- [ ] 4. Initialize shared resources or mocks using `setUp()`.
- [ ] 5. Write `test()` cases grouped by functionality using `group()`.
- [ ] 6. Execute the test suite using the appropriate CLI command.
- [ ] 7. **Feedback Loop**: Run test -> Review stack trace for failures -> Fix implementation or assertions -> Re-run until passing.

## Examples

### Standard Unit Test Suite
Demonstrates grouping, setup, synchronous, and asynchronous testing.

```dart
import 'package:test/test.dart';
import 'package:my_package/calculator.dart';

void main() {
  group('Calculator', () {
    late Calculator calc;

    setUp(() {
      calc = Calculator();
    });

    test('adds two numbers correctly', () {
      expect(calc.add(2, 3), equals(5));
    });

    test('handles asynchronous operations', () async {
      final result = await calc.fetchRemoteValue();
      expect(result, isNotNull);
      expect(result, greaterThan(0));
    });
  });
}
```
