// auth_service.dart - Firebase Authentication Service

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/data_models.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseDatabase _database = FirebaseDatabase.instance;

  // Get current user
  User? get currentUser => _auth.currentUser;

  // Auth state changes stream
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  // Sign up with email and password
  Future<UserCredential> signUp(String email, String password, String name) async {
    try {
      final userCredential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      // Update display name
      await userCredential.user?.updateDisplayName(name);

      // Create user profile in database
      await _createUserProfile(userCredential.user!.uid, name, email);

      return userCredential;
    } catch (e) {
      throw _handleAuthError(e);
    }
  }

  // Sign in with email and password
  Future<UserCredential> signIn(String email, String password) async {
    try {
      return await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (e) {
      throw _handleAuthError(e);
    }
  }

  // Sign out
  Future<void> signOut() async {
    await _auth.signOut();
  }

  // Reset password
  Future<void> resetPassword(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email);
    } catch (e) {
      throw _handleAuthError(e);
    }
  }

  // Create user profile in database
  Future<void> _createUserProfile(String uid, String name, String email) async {
    final userRef = _database.ref().child('users').child(uid);
    await userRef.set({
      'name': name,
      'email': email,
      'createdAt': ServerValue.timestamp,
      'lastLogin': ServerValue.timestamp,
    });
  }

  // Update user profile
  Future<void> updateUserProfile(String uid, {String? name, String? desc}) async {
    final userRef = _database.ref().child('users').child(uid);
    final updates = <String, dynamic>{};

    if (name != null) updates['name'] = name;
    if (desc != null) updates['description'] = desc;
    updates['lastUpdated'] = ServerValue.timestamp;

    await userRef.update(updates);
  }

  // Get user profile
  Future<LocalUser?> getUserProfile(String uid) async {
    try {
      final userRef = _database.ref().child('users').child(uid);
      final snapshot = await userRef.get();

      if (snapshot.exists) {
        final data = snapshot.value as Map<dynamic, dynamic>;
        return LocalUser(
          uid: uid,
          name: data['name'] ?? '',
          email: data['email'] ?? '',
        );
      }
      return null;
    } catch (e) {
      print('Error getting user profile: $e');
      return null;
    }
  }

  // Handle Firebase Auth errors
  Exception _handleAuthError(dynamic error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'weak-password':
          return Exception('Password terlalu lemah');
        case 'email-already-in-use':
          return Exception('Email sudah terdaftar');
        case 'invalid-email':
          return Exception('Format email tidak valid');
        case 'user-disabled':
          return Exception('Akun dinonaktifkan');
        case 'user-not-found':
          return Exception('Email tidak terdaftar');
        case 'wrong-password':
          return Exception('Password salah');
        case 'too-many-requests':
          return Exception('Terlalu banyak percobaan, coba lagi nanti');
        default:
          return Exception('Terjadi kesalahan: ${error.message}');
      }
    }
    return Exception('Terjadi kesalahan tidak dikenal');
  }
}