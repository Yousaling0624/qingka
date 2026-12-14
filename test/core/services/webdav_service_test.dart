import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/webdav_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(ResponseBody Function(RequestOptions options) handler) {
  return Dio(BaseOptions(validateStatus: (_) => true))
    ..httpClientAdapter = _FakeAdapter(handler);
}

ResponseBody _text(String body, int status) {
  return ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: ['application/xml'],
    },
  );
}

const _config = WebDavConfig(
  url: 'https://dav.example.com/qingka',
  username: 'alice',
  password: 'secret',
);

final _expectedAuth = 'Basic ${base64Encode(utf8.encode('alice:secret'))}';

String _multistatus(List<String> hrefs) {
  final responses = hrefs
      .map(
        (href) =>
            '<d:response><d:href>$href</d:href>'
            '<d:propstat><d:prop><d:getlastmodified>Wed, 15 Jan 2026 12:00:00 GMT</d:getlastmodified>'
            '<d:getcontentlength>123</d:getcontentlength></d:prop></d:propstat></d:response>',
      )
      .join();
  return '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">$responses</d:multistatus>';
}

void main() {
  group('normalizeWebDavUrl', () {
    test('adds https and a trailing slash', () {
      expect(
        normalizeWebDavUrl('dav.example.com/qingka'),
        'https://dav.example.com/qingka/',
      );
      expect(normalizeWebDavUrl(' http://host/dav/// '), 'http://host/dav/');
      expect(normalizeWebDavUrl('   '), '');
    });
  });

  group('parsePropfind', () {
    test('filters backup files, decodes hrefs and sorts newest first', () {
      final xml = _multistatus([
        '/qingka/',
        '/qingka/qingka-backup-20260115-120000.json',
        '/qingka/qingka-backup-20260114-090000.json',
        '/qingka/other.json',
        '/qingka/qingka-backup-20260115-120000.json.bak',
      ]);
      final files = WebDavService.parsePropfind(xml);
      expect(files.map((f) => f.name), [
        'qingka-backup-20260115-120000.json',
        'qingka-backup-20260114-090000.json',
      ]);
      expect(files.first.size, 123);
      expect(files.first.lastModified, isNotNull);
    });

    test('handles namespace-less and percent-encoded responses', () {
      const xml =
          '<multistatus><response><href>/qingka%20dir/qingka-backup-20260101-000000.json</href></response></multistatus>';
      final files = WebDavService.parsePropfind(xml);
      expect(files, hasLength(1));
      expect(files.single.name, 'qingka-backup-20260101-000000.json');
    });
  });

  group('testConnection', () {
    test('sends Basic auth and depth 0, accepts 207', () async {
      RequestOptions? captured;
      final dio = _dioWith((options) {
        captured = options;
        return _text(_multistatus(['/qingka/']), 207);
      });
      final message = await WebDavService(dio: dio).testConnection(_config);
      expect(message, '连接成功');
      expect(captured!.method, 'PROPFIND');
      expect(captured!.headers['Authorization'], _expectedAuth);
      expect(captured!.headers['Depth'], '0');
      expect(captured!.uri.toString(), 'https://dav.example.com/qingka/');
    });

    test('creates the folder on 404 with MKCOL', () async {
      final methods = <String>[];
      final dio = _dioWith((options) {
        methods.add(options.method);
        if (options.method == 'PROPFIND') return _text('', 404);
        return _text('', 201);
      });
      final message = await WebDavService(dio: dio).testConnection(_config);
      expect(message, contains('已创建备份目录'));
      expect(methods, ['PROPFIND', 'MKCOL']);
    });

    test('maps 401 to an auth error', () async {
      final dio = _dioWith((_) => _text('', 401));
      expect(
        () => WebDavService(dio: dio).testConnection(_config),
        throwsA(
          isA<WebDavException>().having(
            (e) => e.message,
            'message',
            contains('认证失败'),
          ),
        ),
      );
    });

    test('maps connection errors without leaking credentials', () async {
      final dio = _dioWith((options) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });
      expect(
        () => WebDavService(dio: dio).testConnection(_config),
        throwsA(
          isA<WebDavException>().having(
            (e) => e.message,
            'message',
            contains('无法连接 WebDAV 服务器'),
          ),
        ),
      );
    });
  });

  group('upload and restore', () {
    test('uploads a timestamped JSON file with PUT', () async {
      final requests = <RequestOptions>[];
      final dio = _dioWith((options) {
        requests.add(options);
        if (options.method == 'PROPFIND') return _text(_multistatus([]), 207);
        return _text('', 201);
      });
      final name = await WebDavService(dio: dio).uploadBackup(
        _config,
        '{"app":"qingka"}',
        now: DateTime(2026, 1, 15, 12, 30, 5),
      );

      expect(name, 'qingka-backup-20260115-123005.json');
      expect(requests.map((r) => r.method), ['PROPFIND', 'PUT']);
      final put = requests.last;
      expect(
        put.uri.toString(),
        'https://dav.example.com/qingka/qingka-backup-20260115-123005.json',
      );
      expect(put.data, '{"app":"qingka"}');
      expect(put.headers['Content-Type'], contains('application/json'));
      expect(put.headers['Authorization'], _expectedAuth);
    });

    test('creates the folder before uploading when it is missing', () async {
      final methods = <String>[];
      final dio = _dioWith((options) {
        methods.add(options.method);
        if (options.method == 'PROPFIND') return _text('', 404);
        if (options.method == 'MKCOL') return _text('', 201);
        return _text('', 201);
      });
      await WebDavService(dio: dio).uploadBackup(_config, '{}');
      expect(methods, ['PROPFIND', 'MKCOL', 'PUT']);
    });

    test('lists files and downloads the latest backup', () async {
      final dio = _dioWith((options) {
        if (options.method == 'PROPFIND') {
          expect(options.headers['Depth'], '1');
          return _text(
            _multistatus([
              '/qingka/',
              '/qingka/qingka-backup-20260114-090000.json',
              '/qingka/qingka-backup-20260115-120000.json',
            ]),
            207,
          );
        }
        expect(
          options.uri.toString(),
          'https://dav.example.com/qingka/qingka-backup-20260115-120000.json',
        );
        return _text('{"app":"qingka","version":3}', 200);
      });
      final service = WebDavService(dio: dio);
      final latest = await service.latestBackup(_config);
      expect(latest?.name, 'qingka-backup-20260115-120000.json');
      final content = await service.downloadBackup(_config, latest!.name);
      expect(content, '{"app":"qingka","version":3}');
    });

    test('treats a missing folder as having no backups yet', () async {
      final dio = _dioWith((_) => _text('', 404));
      final files = await WebDavService(dio: dio).listBackups(_config);
      expect(files, isEmpty);
    });
  });
}
