FAR MERIDIAN — macOS QUICK START (Apple Silicon & Intel)
========================================================

1. Unzip FarMeridian_macOS.zip.
2. Because this test build is ad-hoc signed (not notarized with Apple's $99/yr
   Developer Program), macOS Gatekeeper marks downloaded .zip apps with a
   quarantine flag and shows:
     "Far Meridian.app is damaged and can't be opened."

3. ONE-TIME FIX (takes 2 seconds in Terminal on your Mac):
   Open Terminal, go to the folder where you unzipped Far Meridian.app
   (for example Downloads), and run:

     xattr -cr ~/Downloads/"Far Meridian.app"
     open ~/Downloads/"Far Meridian.app"

   (Or drag "Far Meridian.app" into Terminal right after typing `xattr -cr `
    and press Enter, then double-click Far Meridian.app normally!)

4. CONNECT TO LIVE SERVER (Tailscale):
   - Launch Far Meridian.
   - Click MENU (or press [P]) -> Server URL:
       http://100.110.8.12:8787
   - Click CONNECT and LAUNCH!
