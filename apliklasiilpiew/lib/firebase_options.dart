// firebase_options.dart - Updated for ErgoSense project

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      default:
        return android;
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCa8wPx2yrAozQe5hHrdWVS60s0qjfW0Bg',
    appId: '1:291723302038:android:7838bdb6bf293863721eb7',
    messagingSenderId: '291723302038',
    projectId: 'ergosense-40ee2',
    databaseURL: 'https://ergosense-40ee2-default-rtdb.asia-southeast1.firebasedatabase.app',
    storageBucket: 'ergosense-40ee2.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'zppjpLDPucOzIuIP7vMzlN5XNw506zsWTau2G41W',
    appId: '1:675425451996:ios:f7a28578b5d855ac735919',
    messagingSenderId: '675425451996',
    projectId: 'ergosense-40ee2',
    databaseURL: 'https://ergosense-40ee2-default-rtdb.asia-southeast1.firebasedatabase.app/',
    storageBucket: 'ergosense-40ee2.appspot.com',
  );

  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'zppjpLDPucOzIuIP7vMzlN5XNw506zsWTau2G41W',
    appId: '1:675425451996:ios:f7a28578b5d855ac735919',
    messagingSenderId: '675425451996',
    projectId: 'ergosense-40ee2',
    databaseURL: 'https://ergosense-40ee2-default-rtdb.asia-southeast1.firebasedatabase.app/',
    storageBucket: 'ergosense-40ee2.appspot.com',
  );

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'zppjpLDPucOzIuIP7vMzlN5XNw506zsWTau2G41W',
    appId: '1:675425451996:web:90e395f699a71a62735919',
    messagingSenderId: '675425451996',
    projectId: 'ergosense-40ee2',
    databaseURL: 'https://ergosense-40ee2-default-rtdb.asia-southeast1.firebasedatabase.app/',
    storageBucket: 'ergosense-40ee2.appspot.com',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'zppjpLDPucOzIuIP7vMzlN5XNw506zsWTau2G41W',
    appId: '1:675425451996:web:5f9ffd18860de6f4735919',
    messagingSenderId: '675425451996',
    projectId: 'ergosense-40ee2',
    databaseURL: 'https://ergosense-40ee2-default-rtdb.asia-southeast1.firebasedatabase.app/',
    storageBucket: 'ergosense-40ee2.appspot.com',
  );
}