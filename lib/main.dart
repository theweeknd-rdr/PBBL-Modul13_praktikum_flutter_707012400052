import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'config/app_theme.dart';
import 'cubits/auth_cubit.dart';
import 'cubits/auth_state.dart';
import 'cubits/connectivity_cubit.dart';
import 'cubits/post_cubit.dart';
import 'cubits/post_state.dart';
import 'cubits/theme_cubit.dart';
import 'pages/home_page.dart';
import 'services/api_service.dart';
import 'services/local_db.dart';
import 'utils/helpers.dart';

Future<void> main() async {
  // Wajib dipanggil sebelum memakai plugin (SQLite) di dalam main()
  WidgetsFlutterBinding.ensureInitialized();

  final db = LocalDb.instance;

  // Baca tema dari SQLite lebih dulu agar tampilan tidak "berkedip"
  final savedTheme = await ThemeCubit.loadSavedTheme(db);

  runApp(MyApp(api: ApiService(db: db), db: db, initialTheme: savedTheme));
}

class MyApp extends StatelessWidget {
  final ApiService api;
  final LocalDb db;
  final ThemeMode initialTheme;
  final ConnectivityCubit? connectivityCubit;

  const MyApp({
    super.key,
    required this.api,
    required this.db,
    required this.initialTheme,
    this.connectivityCubit,
  });

  @override
  Widget build(BuildContext context) {
    // 1. Daftarkan Cubit agar bisa dipakai di SEMUA halaman
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ThemeCubit(db, initialTheme)),
        if (connectivityCubit != null)
          BlocProvider.value(value: connectivityCubit!)
        else
          BlocProvider(create: (_) => ConnectivityCubit()..startMonitoring()),
        // ..checkLogin() langsung dipanggil saat Cubit dibuat
        BlocProvider(create: (_) => AuthCubit(api)..checkLogin()),
        BlocProvider(create: (_) => PostCubit(api, db)..loadPosts()),
      ],

      // 2. Dengarkan perubahan state, lalu jalankan aksi
      child: MultiBlocListener(
        listeners: [
          BlocListener<AuthCubit, AuthState>(
            listenWhen: (previous, current) => current.message != null,
            listener: (context, state) {
              showMessage(state.message!, isError: state.isError);
            },
          ),
          BlocListener<PostCubit, PostState>(
            listenWhen: (previous, current) => current.message != null,
            listener: (context, state) {
              showMessage(state.message!, isError: state.isError);
            },
          ),
          // Status internet berubah
          BlocListener<ConnectivityCubit, bool>(
            listenWhen: (previous, current) => previous != current,
            listener: (context, isOnline) {
              if (isOnline) {
                // Internet kembali tersambung -> SINKRONISASI OTOMATIS
                context.read<AuthCubit>().checkLogin();
                context.read<PostCubit>().syncPosts(notify: true);
              } else {
                showMessage(
                  'Anda sedang offline, menampilkan data tersimpan',
                  isError: true,
                );
              }
            },
          ),
        ],

        // 3. Aplikasi: tema mengikuti ThemeCubit (terang / gelap)
        child: BlocBuilder<ThemeCubit, ThemeMode>(
          builder: (context, themeMode) {
            return MaterialApp(
              title: 'Blog Post',
              debugShowCheckedModeBanner: false,
              scaffoldMessengerKey: messengerKey,
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: themeMode,
              home: const HomePage(),
            );
          },
        ),
      ),
    );
  }
}
