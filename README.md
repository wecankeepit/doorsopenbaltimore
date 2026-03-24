# doorsopenbaltimore

**Source snapshot** — a point-in-time copy of the working Doors Open Baltimore
codebase with secrets and project-specific identifiers removed.

For an introduction to what Doors Open Baltimore does:
**[wecankeepit.org/doorsopenbaltimore](https://wecankeepit.org/doorsopenbaltimore)**

This is not a maintained open-source project. There is no issue tracker, no PR
workflow, and no guarantee of updates. If you want to run your own instance,
follow the setup guide below.

**Stack:** Flutter (Dart), Firebase (Auth, Firestore, Cloud Functions, Hosting),
Twilio SMS, Google Sign-In, Apple Sign-In, Geolocator.

---

## Architecture

```
lib/                       # Dart source code
├── features/
│   ├── auth/              # Authentication screens (email, phone, Google, Apple)
│   ├── checkin/           # Explorer and volunteer check-in flows
│   ├── chat/              # Group chat
│   ├── greeting/          # New-user greeting / onboarding
│   ├── logs/              # Admin event logs
│   └── sites/             # Site list with distance sorting
├── models/                # Data models (Site, ChatMessage)
├── services/              # Business logic (check-in, auth, badges, SMS, etc.)
├── widgets/               # Reusable widgets (animations, modals, badges)
└── main.dart              # App entry point and auth wrapper

functions/                 # Firebase Cloud Functions (Node.js)
└── index.js               # SMS sending (Twilio), user management, magic link auth

android/                   # Android platform code
ios/                       # iOS platform code
web/                       # Web platform (Flutter web)
public/                    # Firebase Hosting (email verification, privacy, account deletion)
```

---

## Prerequisites

- **Flutter SDK** ≥ 3.9
- **Dart SDK** ≥ 3.9
- **Node.js** ≥ 16 (for Cloud Functions)
- **Firebase CLI**: `npm install -g firebase-tools`
- A **Firebase project** (Blaze plan required for Cloud Functions)
- A **Twilio** account (for SMS features — optional if you remove SMS functionality)

---

## Setup Guide

### 1. Create a Firebase Project

1. Go to [Firebase Console](https://console.firebase.google.com/)
2. Create a new project
3. Enable these services:
   - **Authentication** (Email/Password, Google, Apple, Phone providers)
   - **Cloud Firestore** (start in production mode)
   - **Cloud Functions** (requires Blaze billing plan)
   - **Hosting**
4. Register **Android** and **iOS** apps in Project Settings

### 2. Configure Firebase

Run the FlutterFire CLI to generate your platform config files:

```bash
dart pub global activate flutterfire_cli
flutterfire configure
```

This will generate `lib/firebase_options.dart`, `android/app/google-services.json`,
and `ios/Runner/GoogleService-Info.plist` with your project values.

### 3. Update Project References

Search for `your-firebase-project-id` in the codebase and replace with your
actual Firebase project ID. Key locations:
- `.firebaserc`
- `public/index.html` (Firebase JS SDK config)
- `firebase.json`

Search for `com.example.doorsopenbaltimore` and replace with your own
app bundle ID / package name.

### 4. Configure Twilio (optional)

Set Twilio credentials for Cloud Functions:

```bash
firebase functions:config:set \
  twilio.account_sid="YOUR_SID" \
  twilio.auth_token="YOUR_TOKEN" \
  twilio.phone_number="+1XXXXXXXXXX"
```

### 5. Install Dependencies and Run

```bash
# Flutter app
flutter pub get
flutter run

# Cloud Functions
cd functions
npm install
cd ..
firebase deploy --only functions
```

### 6. Deploy

```bash
# Deploy Firestore rules and indexes
firebase deploy --only firestore:rules,firestore:indexes

# Deploy Cloud Functions
firebase deploy --only functions

# Deploy hosted pages
firebase deploy --only hosting

# Build and run Flutter app
flutter build apk      # Android
flutter build ios       # iOS
```

---

## License

CC0 1.0 Universal — this work is dedicated to the public domain.
See [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) for details.

## Legal / Copyright

Knowledge lives in relationship, not ownership.

---

*This snapshot was generated on 2026-03-23.*
