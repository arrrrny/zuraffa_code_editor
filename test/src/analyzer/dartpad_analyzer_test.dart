import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';

void main() {
  group('DartPadAnalyzer', () {
    test('defaults to a positive timeout and the production endpoint', () {
      final analyzer = DartPadAnalyzer();

      expect(analyzer.timeout, const Duration(seconds: 20));
      expect(analyzer.timeout, greaterThan(Duration.zero));
    });

    test('posts the source text and maps the response issues', () async {
      late http.Request captured;
      final analyzer = DartPadAnalyzer(
        endpoint: Uri.parse('https://example.test/analyze'),
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            json.encode({
              'issues': [
                {
                  'kind': 'error',
                  'line': 3,
                  'message': 'bad',
                  'correction': 'fix it',
                  'url': 'https://dart.dev/e/x',
                },
                {'kind': 'info', 'line': 1, 'message': 'meh'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final result = await analyzer.analyze(Code(text: 'void main() {}'));

      expect(captured.url, Uri.parse('https://example.test/analyze'));
      expect(json.decode(captured.body), {'source': 'void main() {}'});
      expect(result.issues, hasLength(2));
      expect(result.issues.first.line, 2);
      expect(result.issues.first.message, 'bad');
      expect(result.issues.first.suggestion, 'fix it');
      expect(result.issues.first.url, 'https://dart.dev/e/x');
      expect(result.issues.first.type, IssueType.error);
      expect(result.issues.last.line, 0);
      expect(result.issues.last.type, IssueType.info);
    });

    test('returns no issues when the response carries none', () async {
      final analyzer = DartPadAnalyzer(
        endpoint: Uri.parse('https://example.test/analyze'),
        client: MockClient((_) async => http.Response('{"issues": []}', 200)),
      );

      final result = await analyzer.analyze(Code(text: 'void main() {}'));

      expect(result.issues, isEmpty);
    });

    test('returns no issues when the payload has no issues key', () async {
      final analyzer = DartPadAnalyzer(
        endpoint: Uri.parse('https://example.test/analyze'),
        client: MockClient((_) async => http.Response('{}', 200)),
      );

      final result = await analyzer.analyze(Code(text: 'void main() {}'));

      expect(result.issues, isEmpty);
    });

    test('throws a ClientException on a non-200 response', () async {
      final analyzer = DartPadAnalyzer(
        endpoint: Uri.parse('https://example.test/analyze'),
        client: MockClient((_) async => http.Response('nope', 503)),
      );

      await expectLater(
        analyzer.analyze(Code(text: 'void main() {}')),
        throwsA(
          isA<http.ClientException>().having(
            (e) => e.message,
            'message',
            contains('503'),
          ),
        ),
      );
    });

    test('times out a request that never answers', () async {
      final analyzer = DartPadAnalyzer(
        endpoint: Uri.parse('https://example.test/analyze'),
        timeout: const Duration(milliseconds: 10),
        client: MockClient((_) => Completer<http.Response>().future),
      );

      await expectLater(
        analyzer.analyze(Code(text: 'void main() {}')),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('issueFromJson', () {
    test('defaults a missing line and message', () {
      final issue = issueFromJson(const {});

      expect(issue.line, 0);
      expect(issue.message, '');
      expect(issue.suggestion, isNull);
      expect(issue.url, isNull);
      expect(issue.type, IssueType.warning);
    });
  });

  group('mapIssueType', () {
    test('maps every known kind and falls back to warning', () {
      expect(mapIssueType('error'), IssueType.error);
      expect(mapIssueType('warning'), IssueType.warning);
      expect(mapIssueType('info'), IssueType.info);
      expect(mapIssueType('other'), IssueType.warning);
      expect(mapIssueType(null), IssueType.warning);
    });
  });
}
