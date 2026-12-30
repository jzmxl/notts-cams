# Notts Cams

An iPhone app for the traffic cameras in Nottingham and Nottinghamshire. Add one or more addresses and it shows every camera you will drive past, in order.

- **Install:** download `NottsCams.ipa` from the latest release and sign it with your own certificate.
- **Looks:** Road sign, Map and film strip, or Control room. Tap the palette button to switch at any time.
- **Pictures:** these are stills, not video. Each camera sends a new one roughly every 75 seconds, and the app shows the time it was taken.
- **Routes:** worked out by Apple Maps with current traffic. The app shows cameras within 50 metres of the route.

There is no account, server or tracking. The pictures and the camera list come straight from [Nottingham Travelwise](https://www.nottinghamtravelwise.org.uk), which has not published any terms for reusing them. This app is unofficial, so ask the council before sharing it widely.

`ios/Sources/Core.swift` holds the camera list and route matching, and `test/run.sh` checks it against real routes. Every push to `main` builds the app and takes screenshots in a simulator.

Fonts: Overpass, Figtree and IBM Plex Sans Condensed, under the licences in `ios/Fonts`.
