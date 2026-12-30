# Pagdandi

**Offline maps and motorcycle routes on the Royal Enfield Himalayan 450's Tripper Dash, from an iPhone.**

> **Not yet tried on a real motorcycle.** It works against a pretend dash written from the same notes other working apps use. Until someone connects it to a bike, treat it as an experiment. If you try it, please open an issue and say what happened.

![The dash showing a mountain road, a city at night, nearby fuel and the weather](docs/dash.png)

*Drawn by the app's own code. The speeds, distances and weather are samples.*

Pagdandi (पगडंडी) means a footpath.

## What it does

- **Works with no signal.** The map, the routes, rerouting and place search all run on the phone. Manali to Leh is worked out in about 10 milliseconds on a laptop, with no internet.
- **Routes for motorcycles.** Respects roads closed to motorcycles and banned turns. Stays off expressways unless you ask, because India bans two-wheelers on most of them. Choose fastest or quieter roads, avoid unpaved roads, add stops.
- **Your phone stays in your pocket.** The picture is drawn on the processor and not the graphics chip, because iPhones stop graphics work when locked.
- **The joystick works.** Down changes the page, left and right zoom, press shows the whole route.
- **Fuel without touching the phone.** Pick a pump from the list with the joystick and it becomes your next stop.
- **Spoken directions** in English and Hindi, over your music.
- **Follow a GPX track**, and share every ride you record as one.
- **Paste a Google Maps link** and ride there.
- **Spotify or Apple Music** on the dash, with the joystick to change songs.
- **Live traffic and road closures**, if you add a free TomTom key. It plans around them, and looks again every five minutes as you ride.
- **Trip, weather and photo pages**, a night map after sunset, and reconnecting by itself.

No account, no ads, no tracking.

![Choosing a route, riding by day and night, and search](docs/phone.png)

*From the iPhone simulator, on a pretend ride.*

## What an iPhone cannot do

- **CarPlay.** An iPhone cannot show its own CarPlay on this dash. That is why this has its own maps.
- **Other music players.** iPhones do not tell one app what another is playing. Spotify works because it has its own web service.
- **Who is calling.** Apple tells apps that the phone is ringing, but not the name or number. The dash can only say there is a call.

On Android, [REau](https://github.com/murkiriel/reau) puts real Android Auto on the dash.

## Put it on your iPhone

It is not in the App Store. You need a Mac with Xcode, and a free Apple ID.

1. Download this repository and open `Pagdandi.xcodeproj`.
2. Choose the Pagdandi target, then Signing & Capabilities, and pick your team.
3. Plug in your iPhone and press Run.

With a free Apple ID the app stops opening after 7 days, and pressing Run again renews it.

Then, in the app:

1. Download a map over Wi-Fi.
2. On the bike, set the Tripper to its **Digital** screen. It makes a Wi-Fi network named `RE_` and some letters and numbers.
3. Join it in the iPhone's Settings. The password is `12345678`.
4. In Pagdandi, open **Tripper Dash**, type the same name, and connect.

You can see all of it at home first: plan a route and press **Preview**.

## Spotify

Needs Spotify Premium, and mobile data while you ride.

1. On [Spotify's developer page](https://developer.spotify.com/dashboard), create an app. Add `pagdandi://spotify` as its redirect address.
2. In Pagdandi, open **Settings**, choose Spotify, paste the Client ID, and sign in.

## Live traffic

Get a free key from [TomTom](https://developer.tomtom.com) and paste it under **Settings**, Traffic. The free allowance was 2,500 requests a month in December 2026. A ride uses about 12 an hour, plus up to 6 for each route you plan. Read TomTom's own terms before using it for anything but yourself.

## Known gaps

- Spotify and live traffic are tested against made-up replies, not yet with real accounts.
- Both need the phone to use mobile data while it is joined to the dash's Wi-Fi. That has not been tried on a bike.

- Maps cover India only for now. `tools/packs.sh` builds other places.
- Routes are as good as OpenStreetMap. Even with live traffic on, small mountain roads are often not covered, so ask locally about closed passes and landslides.
- Arrival times are estimates from the kind of road and how much it bends.
- Unpaved roads are only known where someone has mapped the surface.
- Turns banned by more than one junction at once are not understood.
- Shared Google Maps links that carry only a name are looked up by that name.
- There is no Android version yet.

## Safety

Set your route before you ride. Look at the road, not the dash. Maps can be wrong.

## How it is built

| Part | What it is |
| --- | --- |
| `DashCore` | Messages, pairing and video packets. No sockets and no clock, so timings can be tested. |
| `DashLink` | Sockets and Apple's H.264 encoder. |
| `DashMap` | Reads PMTiles maps and draws them. |
| `Roads` | Routes, directions, guidance and place search. |
| `PagdandiApp` | The screens. |
| `roadpack` | Turns OpenStreetMap data into the road files. |

`swift run -c release checks` runs the tests. They include a pretend dash on real network sockets, and check that the video it receives decodes to the right pictures. This works on a Mac without Xcode.

## Thanks

To the people who worked out how the dash talks: better-dash, Open Dash, Moto Deck and TripperDash++. See [NOTICE](NOTICE). Map data © OpenStreetMap contributors. Tiles by Protomaps.

Apache License 2.0. Not connected with Royal Enfield, Apple or Google.
