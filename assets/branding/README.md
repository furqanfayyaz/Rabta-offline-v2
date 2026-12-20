# RabtaOffline logo

`rabta_logo.png` is the generated transparent source artwork: an emerald
R/speech bubble with three connected nodes representing offline mesh messaging.

Flutter uses it through `RabtaLogo` on onboarding and the main app header.
Android keeps an identical native resource at
`android/app/src/main/res/drawable-nodpi/rabta_logo.png`. Its XML wrappers provide
legacy rectangular/round icons and adaptive launcher layers with a dark
background and proportional foreground inset. The app manifest names both
regular and round launcher resources.

Keep the Flutter and Android PNG copies identical when replacing the artwork.
Native launchers apply their own masks and themed icon settings; final device
appearance remains unverified until checked on a phone.
