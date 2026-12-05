// ============================================================
// KONFIGURASI ALAMAT API
// ============================================================
// Jalankan Laravel dengan perintah:
//   php artisan serve --host=0.0.0.0 --port=8000
//
// Ganti [ip] dengan IP laptop kamu (cek lewat perintah `ipconfig`).
// HP / emulator dan laptop harus berada di jaringan yang sama.
// Untuk Android Emulator, bisa juga memakai '10.0.2.2'.

class ApiConfig {
  static const String ip = String.fromEnvironment(
    'API_IP',
    defaultValue: '192.168.18.249',
  );
  static const String port = String.fromEnvironment(
    'API_PORT',
    defaultValue: '8000',
  );

  // Hasil akhirnya: http://<ip>:<port>/api
  static const String baseUrl = 'http://$ip:$port/api';
}
