# Standalone iPhone backend connection fix

The installed app's processed Info.plist did not contain ALINE_API_BASE_URL. Xcode's Aline Cloud launch environment supplied it during Command-R, but a later Home Screen launch had no such environment. In Debug, APIClient therefore fell back to http://127.0.0.1:8000 (the phone itself). Google could open and return successfully while the subsequent backend profile request failed to connect.

Debug-Info.plist and Release-Info.plist now explicitly contain ALINE_API_BASE_URL = $(ALINE_API_BASE_URL). Xcode expands the existing target build setting into the app's bundle. This fixes the missing key without changing the hosted address, authentication flow, UI, account data, developer team or bundle identifier.

Verification used Xcode's newly processed app Info.plist, which now contains https://aline-backend-s4n8.onrender.com. A native executable compiled with the actual APIClient and SupabaseAuth files was placed in local app-bundle fixtures and run without Xcode's launch environment:

- The previous device build metadata reproduced localhost.
- The new processed bundle metadata selected the hosted backend.
- An explicit local-development environment override still selected localhost.

Both source plists pass lint and contain the build-setting placeholder. Full command-line app builds remain blocked by this session's Swift macro/Simulator service access, so normal Xcode install and physical-device sign-in are still required.

Install with Aline Cloud and Command-R once. Then stop the Xcode run and reopen Aline from the iPhone Home Screen. Retry Google sign-in, or allow an already saved valid session to restore. The existing account and resume do not need to be reset. No backend deployment is required.
