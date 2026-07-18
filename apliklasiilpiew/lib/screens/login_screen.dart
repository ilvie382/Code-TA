import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import '../theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  bool _loading    = false;
  String? _error;

  Future<void> _login() async {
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
    setState(() { _loading = true; _error = null; });
    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email, password: pass,
      );

      final uid = credential.user?.uid;
      if (uid != null) {
        final profileRef = FirebaseDatabase.instance.ref('users/$uid');
        await profileRef.update({
          'lastLogin': ServerValue.timestamp,
        });
      }

      if (mounted) Navigator.pushReplacementNamed(context, '/home');
    } on FirebaseAuthException catch (e) {
      setState(() { _error = e.message; });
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
              Text('Masuk ke ErgoSense', style: AppTextStyle.display.copyWith(fontSize: 36)),
              const SizedBox(height: 8),
              Text('Silahkan login untuk melanjutkan',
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
                  hintText: 'Password',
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
                onPressed: _loading ? null : _login,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _loading
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text('Masuk', style: AppTextStyle.body.copyWith(
                        color: Colors.white, fontWeight: FontWeight.w700,
                      )),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pushNamed(context, '/register'),
                child: Text('Belum punya akun? Daftar sekarang', style: AppTextStyle.bodySmall.copyWith(color: AppColors.accent)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
