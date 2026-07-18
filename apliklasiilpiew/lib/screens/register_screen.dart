import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import '../theme.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  bool _loading    = false;
  String? _error;

  Future<void> _register() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;

    if (email.isEmpty || pass.isEmpty) {
      setState(() { _error = "Email dan Password tidak boleh kosong!"; });
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      setState(() { _error = "Format email tidak valid!"; });
      return;
    }
    if (pass.length < 6) {
      setState(() { _error = "Password minimal 6 karakter!"; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email, password: pass,
      );

      final uid = credential.user?.uid;
      if (uid != null) {
        final profileRef = FirebaseDatabase.instance.ref('users/$uid');
        await profileRef.set({
          'email': email,
          'displayName': email.split('@').first,
          'createdAt': ServerValue.timestamp,
          'lastLogin': ServerValue.timestamp,
        });
      }

      if (mounted) Navigator.pushReplacementNamed(context, '/login');
    } on FirebaseAuthException catch (e) {
      setState(() { _error = e.message ?? 'Gagal mendaftar'; });
    } finally {
      if (mounted) setState(() { _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Daftar ke ErgoSense', style: AppTextStyle.display.copyWith(fontSize: 36)),
              const SizedBox(height: 8),
              Text('Buat akun baru untuk memulai monitoring',
                  style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted)),
              const SizedBox(height: 48),
              TextField(
                controller: _emailCtrl,
                style: AppTextStyle.body,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  hintText: 'Masukkan email',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passCtrl,
                obscureText: true,
                style: AppTextStyle.body,
                decoration: const InputDecoration(
                  labelText: 'Password',
                  hintText: 'Password (min 6 karakter)',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: AppTextStyle.bodySmall.copyWith(
                  color: AppColors.statusBad,
                )),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _loading ? null : _register,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.bgElevated,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
                child: Text('Daftar', style: AppTextStyle.body),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pushReplacementNamed(context, '/login'),
                child: Text('Sudah punya akun? Masuk sekarang', style: AppTextStyle.bodySmall.copyWith(color: AppColors.accent)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
