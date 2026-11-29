#!/bin/bash
flutter clean
flutter build ipa --release
rm -f "build/PageSleuth.xcarchive"
mv build/ios/archive/Runner.xcarchive "build/PageSleuth.xcarchive"

flutter build appbundle --release
rm -f "build/PageSleuth.aab"
mv build/app/outputs/bundle/release/app-release.aab "build/PageSleuth.aab"
