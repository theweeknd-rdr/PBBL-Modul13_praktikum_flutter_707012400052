import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:praktikum_flutter_707012400052/cubits/auth_cubit.dart';
import 'package:praktikum_flutter_707012400052/cubits/connectivity_cubit.dart';
import 'package:praktikum_flutter_707012400052/cubits/post_cubit.dart';
import 'package:praktikum_flutter_707012400052/cubits/theme_cubit.dart';
import 'package:praktikum_flutter_707012400052/main.dart';
import 'package:praktikum_flutter_707012400052/models/post.dart';
import 'package:praktikum_flutter_707012400052/models/upload_file.dart';
import 'package:praktikum_flutter_707012400052/models/user.dart';
import 'package:praktikum_flutter_707012400052/services/api_service.dart';
import 'package:praktikum_flutter_707012400052/services/local_db.dart';

class FakeConnectivity implements Connectivity {
  final StreamController<List<ConnectivityResult>> _controller =
      StreamController<List<ConnectivityResult>>.broadcast();
  List<ConnectivityResult> current;

  FakeConnectivity([this.current = const [ConnectivityResult.wifi]]);

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => current;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      _controller.stream;

  void emitStatus(List<ConnectivityResult> results) {
    current = results;
    _controller.add(results);
  }

  Future<void> dispose() => _controller.close();
}

Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxTries = 60,
}) async {
  for (var i = 0; i < maxTries; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  late LocalDb db;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('blog_post_m13_test_');
    db = LocalDb.forTest(p.join(tempDir.path, 'blog_post_test.db'));
  });

  tearDown(() async {
    await db.close();
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  test('LocalDb menyimpan sesi, settings/tema, dan cache artikel SQLite',
      () async {
    final user = User(id: 1, name: 'Budi', email: 'budi@example.com');
    await db.saveSession('token-abc', user);
    expect(await db.getToken(), 'token-abc');
    expect((await db.getSessionUser())?.name, 'Budi');

    await db.updateSessionUser(
      User(id: 1, name: 'Budi Santoso', email: 'budi@example.com'),
    );
    expect((await db.getSessionUser())?.name, 'Budi Santoso');
    expect(await db.getToken(), 'token-abc');

    final themeCubit = ThemeCubit(db, await ThemeCubit.loadSavedTheme(db));
    expect(themeCubit.state, ThemeMode.light);
    await themeCubit.toggleTheme();
    expect(themeCubit.state, ThemeMode.dark);
    expect(await ThemeCubit.loadSavedTheme(db), ThemeMode.dark);
    await themeCubit.close();

    final post1 = Post(
      id: 1,
      userId: 1,
      title: 'Artikel Satu',
      content: 'Konten satu',
      createdAt: DateTime(2026, 12, 1, 8, 0),
      updatedAt: DateTime(2026, 12, 1, 8, 0),
    );
    final post2 = Post(
      id: 2,
      userId: 1,
      title: 'Artikel Dua',
      content: 'Konten dua',
      createdAt: DateTime(2026, 12, 2, 9, 0),
      updatedAt: DateTime(2026, 12, 2, 9, 0),
    );
    await db.replacePosts([post1, post2]);
    final cached = await db.getPosts();
    expect(cached.length, 2);
    expect(cached.first.id, 2);

    await db.savePost(
      Post(
        id: 2,
        userId: 1,
        title: 'Artikel Dua Diubah',
        content: 'Konten baru',
        createdAt: post2.createdAt,
        updatedAt: post2.updatedAt,
      ),
    );
    expect((await db.getPost(2))?.title, 'Artikel Dua Diubah');

    await db.deletePost(1);
    expect((await db.getPosts()).length, 1);

    await db.clearSession();
    expect(await db.getToken(), isNull);
    expect(await db.getSessionUser(), isNull);
  });

  test('Offline-first cache, persistent AuthCubit, dan blokir mutasi offline',
      () async {
    await db.saveSession(
      'tok-offline',
      User(id: 7, name: 'Budi Offline', email: 'budi@example.com'),
    );
    await db.replacePosts([
      Post(
        id: 11,
        userId: 7,
        title: 'Artikel Cache SQLite',
        content: 'Harus tetap muncul saat server mati.',
        createdAt: DateTime(2026, 12, 3, 7, 30),
        updatedAt: DateTime(2026, 12, 3, 7, 30),
      ),
    ]);
    await db.saveLastSync(DateTime(2026, 12, 3, 7, 30));

    final offlineClient = MockClient((_) async {
      throw const SocketException('Server mati');
    });
    final offlineApi = ApiService(client: offlineClient, db: db);
    final authCubit = AuthCubit(offlineApi);
    final postCubit = PostCubit(offlineApi, db);

    await authCubit.checkLogin();
    expect(authCubit.state.isLoggedIn, isTrue);
    expect(authCubit.state.user?.name, 'Budi Offline');

    await postCubit.loadPosts();
    expect(postCubit.state.isOffline, isTrue);
    expect(postCubit.state.posts.length, 1);
    expect(postCubit.state.posts.first.title, 'Artikel Cache SQLite');

    await postCubit.loadPostDetail(11);
    expect(postCubit.state.posts.first.content,
        'Harus tetap muncul saat server mati.');

    final created = await postCubit.createPost('Baru', 'Konten');
    expect(created, isFalse);
    expect(
      postCubit.state.message,
      'Tidak ada koneksi. Tambah, ubah, dan hapus artikel '
      'hanya bisa dilakukan saat online.',
    );

    // Jika server membalas 401 pada checkLogin, sesi harus dibersihkan
    final client401 = MockClient(
      (_) async => http.Response(jsonEncode({'message': 'Unauthenticated.'}), 401),
    );
    final auth401 = AuthCubit(ApiService(client: client401, db: db));
    await auth401.checkLogin();
    expect(auth401.state.isLoggedIn, isFalse);
    expect(await db.getToken(), isNull);

    await auth401.close();
    await authCubit.close();
    await postCubit.close();
  });

  test('AuthCubit & PostCubit CRUD online (409, 401, multipart create/update/delete)',
      () async {
    final mockClient = MockClient((request) async {
      if (request.url.path.endsWith('/auth/register')) {
        return http.Response(
          jsonEncode({'message': 'Email sudah terdaftar'}),
          409,
        );
      }
      if (request.url.path.endsWith('/auth/login')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['password'] != 'praktikum123') {
          return http.Response(
            jsonEncode({'message': 'Email atau password salah'}),
            401,
          );
        }
        return http.Response(
          jsonEncode({
            'access_token': 'tok-123',
            'user': {
              'id': 1,
              'name': 'Budi Santoso',
              'email': 'budi@example.com',
            },
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/posts') && request.method == 'POST') {
        return http.Response(
          jsonEncode({
            'id': 10,
            'user_id': 1,
            'title': 'Post Baru',
            'content': 'Konten post',
            'file_name': 'gambar.png',
            'file_url': 'http://192.168.18.249:8000/api/posts/10/file',
            'created_at': '2026-12-03T10:00:00.000000Z',
            'updated_at': '2026-12-03T10:00:00.000000Z',
          }),
          201,
        );
      }
      if (request.url.path.endsWith('/posts/10') && request.method == 'POST') {
        return http.Response(
          jsonEncode({
            'id': 10,
            'user_id': 1,
            'title': 'Post Diubah',
            'content': 'Konten baru',
            'file_name': null,
            'file_url': null,
            'created_at': '2026-12-03T10:00:00.000000Z',
            'updated_at': '2026-12-03T10:05:00.000000Z',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/posts/10') && request.method == 'DELETE') {
        return http.Response(
            jsonEncode({'message': 'Post berhasil dihapus'}), 200);
      }
      return http.Response('{}', 404);
    });

    final api = ApiService(client: mockClient, db: db);
    final authCubit = AuthCubit(api);
    final postCubit = PostCubit(api, db);

    expect(
      await authCubit.register('Budi', 'budi@example.com', 'praktikum123'),
      isFalse,
    );
    expect(authCubit.state.isError, isTrue);
    expect(authCubit.state.message, 'Email sudah terdaftar');

    expect(await authCubit.login('budi@example.com', 'salah'), isFalse);
    expect(authCubit.state.message, 'Email atau password salah');

    expect(await authCubit.login('budi@example.com', 'praktikum123'), isTrue);
    expect(authCubit.state.isLoggedIn, isTrue);
    expect(await api.getToken(), 'tok-123');
    expect((await db.getSessionUser())?.email, 'budi@example.com');

    final created = await postCubit.createPost(
      'Post Baru',
      'Konten post',
      file: UploadFile(name: 'gambar.png', bytes: Uint8List.fromList([1, 2, 3])),
    );
    expect(created, isTrue);
    expect(postCubit.state.posts.first.hasImage, isTrue);
    expect((await db.getPost(10))?.title, 'Post Baru');

    final updated = await postCubit.updatePost(
      10,
      'Post Diubah',
      'Konten baru',
      removeFile: true,
    );
    expect(updated, isTrue);
    expect(postCubit.state.posts.first.hasFile, isFalse);
    expect((await db.getPost(10))?.title, 'Post Diubah');

    expect(await postCubit.deletePost(10), isTrue);
    expect(postCubit.state.posts, isEmpty);
    expect(await db.getPost(10), isNull);

    await authCubit.close();
    await postCubit.close();
  });

  testWidgets('HomePage auto-sync saat ConnectivityCubit kembali online & toggle tema',
      (WidgetTester tester) async {
    var fetchCount = 0;
    final mockClient = MockClient((request) async {
      if (request.url.path.endsWith('/posts')) {
        fetchCount++;
        final posts = [
          {
            'id': 1,
            'user_id': 1,
            'title': 'Belajar SQLite Flutter',
            'content': 'Materi Praktikum Modul 13.',
            'file_name': null,
            'file_url': null,
            'created_at': '2026-12-03T10:00:00.000000Z',
            'updated_at': '2026-12-03T10:00:00.000000Z',
          },
          if (fetchCount >= 2)
            {
              'id': 2,
              'user_id': 1,
              'title': 'Artikel Baru Hasil Sync',
              'content': 'Muncul otomatis saat online kembali.',
              'file_name': null,
              'file_url': null,
              'created_at': '2026-12-03T11:00:00.000000Z',
              'updated_at': '2026-12-03T11:00:00.000000Z',
            },
        ];
        return http.Response(jsonEncode(posts), 200);
      }
      return http.Response('{}', 404);
    });

    final fakeConn = FakeConnectivity([ConnectivityResult.wifi]);
    final connCubit = ConnectivityCubit(connectivity: fakeConn);
    await tester.runAsync(() async {
      await db.database; // buka SQLite lebih dulu di isolate nyata
      await connCubit.startMonitoring();
    });

    await tester.pumpWidget(
      MyApp(
        api: ApiService(client: mockClient, db: db),
        db: db,
        initialTheme: ThemeMode.light,
        connectivityCubit: connCubit,
      ),
    );
    await pumpUntilFound(tester, find.text('Belajar SQLite Flutter'));

    expect(find.text('Halo, Tamu 👋'), findsOneWidget);
    expect(find.text('Belajar SQLite Flutter'), findsOneWidget);

    // Simulasikan koneksi terputus
    fakeConn.emitStatus([ConnectivityResult.none]);
    await pumpUntilFound(
      tester,
      find.text('Anda sedang offline, menampilkan data tersimpan'),
    );
    expect(find.text('Anda sedang offline, menampilkan data tersimpan'),
        findsOneWidget);

    // Simulasikan koneksi kembali -> auto-sync
    fakeConn.emitStatus([ConnectivityResult.wifi]);
    await pumpUntilFound(tester, find.text('Artikel Baru Hasil Sync'));
    await pumpUntilFound(tester, find.text('Data berhasil disinkronkan 🔄'));
    expect(find.text('Data berhasil disinkronkan 🔄'), findsOneWidget);
    expect(find.text('Artikel Baru Hasil Sync'), findsOneWidget);

    // Toggle dark mode -> tersimpan ke SQLite settings
    await tester.tap(find.byTooltip('Mode gelap'));
    await pumpUntilFound(tester, find.byTooltip('Mode terang'));
    final saved = await tester.runAsync(() => ThemeCubit.loadSavedTheme(db));
    expect(saved, ThemeMode.dark);
    expect(find.byTooltip('Mode terang'), findsOneWidget);

    await tester.runAsync(() async {
      await db.close();
      await fakeConn.dispose();
    });
  });
}
