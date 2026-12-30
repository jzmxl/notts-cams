# Notts Cams

An iPhone app for the traffic cameras in Nottingham and Nottinghamshire. Add one or more addresses and it shows every camera you will drive past, in order, and how busy each one is.

- **Install:** download `NottsCams.ipa` from the latest release and sign it with your own certificate. If your signing tool can't handle widgets, use `NottsCams-without-widgets.ipa`.
- **Looks:** Road sign, Map and film strip, or Control room. Switch at any time in Settings.
- **Pictures:** these are stills, not video. Each Nottinghamshire camera sends a new one roughly every 75 seconds, and the app shows the time it was taken.
- **Busy rating:** the iPhone counts the vehicles in each picture. It leaves out places where cars are always parked, which were learned by watching each camera for three hours on one afternoon. Fog and glare make it less accurate. After dark it misses distant vehicles, so it needs fewer to say busy, and shows no rating instead of quiet.
- **Last half hour:** open a camera to play back the pictures the app has loaded.
- **Roadworks and accidents:** motorways and trunk roads work straight away. Local roads need your own free TomTom key, added in Settings.
- **Motorway cameras:** off until you turn them on in Settings. National Highways' pictures are Crown copyright. They are for your own private use, and none are kept in this repo or its downloads.
- **Widgets:** a camera, a trip with a picture, or a trip time. iOS decides how often they update.
- **Morning check:** Home Assistant sends you the journey time. `home-assistant/morning-check.yaml` has the automation.

There is no account, server or tracking. Keys and links that you add stay in the iPhone's Keychain.

## Where it comes from

- Pictures and camera list: [Nottingham Travelwise](https://www.nottinghamtravelwise.org.uk) and [Derbyshire County Council](https://www.derbyshire.gov.uk)
- Motorway camera positions and incidents: [Traffic Cameras UK](https://trafficcameras.uk), from National Highways
- Local roadworks: TomTom
- Routes and maps: Apple Maps
- Vehicle counting: [YOLOX](https://github.com/Megvii-BaseDetection/YOLOX), under Apache 2.0
- Fonts: Overpass, Figtree and IBM Plex Sans Condensed, under the licences in `ios/Fonts`

This app is unofficial. The councils have not published terms for reusing their pictures, and National Highways needs a licence for anything beyond private use, so ask them before sharing the app widely. Don't use it while driving.

`ios/Shared/Core.swift` holds the camera list, route matching and ratings, and `test/run.sh` checks it against real routes. Every push to `main` builds the app and takes screenshots in a simulator.
