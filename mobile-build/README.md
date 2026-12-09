# SEBA mobile app build setup

This folder contains three separate Capacitor app shells using the existing web app files.

## Apps
- Admin: bd.seba.admin
- Customer: bd.seba.customer
- Driver: bd.seba.driver

## Build prerequisites
- Node.js 20+
- Android Studio + Android SDK for Android builds
- macOS + Xcode for iOS builds
- A Google Play upload keystore for a signed Play Store AAB
- Apple Developer account and signing assets for App Store distribution

## Initialize native projects
Run these commands from this folder:

```sh
npm install
npx cap add android --config apps/admin/capacitor.config.ts
npx cap add android --config apps/customer/capacitor.config.ts
npx cap add android --config apps/driver/capacitor.config.ts
```

For iOS, run on a Mac with Xcode:

```sh
npx cap add ios --config apps/admin/capacitor.config.ts
npx cap add ios --config apps/customer/capacitor.config.ts
npx cap add ios --config apps/driver/capacitor.config.ts
```

After changing web files, run the matching `npx cap sync` command from package.json.
Open each generated native project in Android Studio or Xcode to configure signing and build.

## Important
These are source wrappers, not signed release binaries. No AAB/APK/IPA is produced by committing these files. A Play Store AAB must be signed with the owner's upload key; an iOS App Store build must be signed with the owner's Apple Developer credentials. Do not commit private signing keys, passwords, or service-role keys.
