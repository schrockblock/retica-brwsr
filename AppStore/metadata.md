# App Store listing — ReTiCABrwsr

Character limits are App Store Connect's. Counts are for the text as written.

## Name (30)
ReTiCABrwsr

## Subtitle (30)
NomadNet Browser for Reticulum   ← 30 chars

## Keywords (100, comma-separated, no spaces)
```
mesh,lora,offgrid,rns,micron,decentralized,p2p,encrypted,radio,ham,packet,node,resilient,privacy,web
```
Exactly 100 characters. Words already in the name or subtitle (nomadnet, browser, reticulum) are left
out — Apple indexes those anyway, so repeating them wastes space. No other apps' names (Sideband,
Columba, MeshChat, Meshtastic): Apple rejects keywords that use other products' names or trademarks.

Alternates if you want to swap any out: `nomad`, `network`, `bbs`, `forum`, `tor`, `offline`,
`community`, `serverless`, `amateur`.

## Promotional text (170)
Browse NomadNet pages on the Reticulum mesh — search engines, forums and personal sites — over
encrypted links, with tabs, bookmark folders and live node discovery.

## Description (4000)
ReTiCABrwsr is a browser for NomadNet, the page network that runs on Reticulum — an encrypted,
decentralized mesh that works over the internet, LoRa radios, packet radio and more, with no
central servers.

Enter a node's address, or pick one from the list of nodes announcing themselves near you, and the
app finds a route, opens an end-to-end encrypted link and loads the page. Pages are written in
Micron, NomadNet's markup, and render as their authors intended: colours, headings, alignment,
ASCII art and all.

FEATURES
• Load any NomadNet page by its node address
• Follow links between pages and nodes, with back and forward
• Fill in and submit forms — search engines, guestbooks, forums
• Tabs, restored with their pages when you relaunch
• Bookmarks, organised into folders
• Discover: a live list of NomadNet nodes as they announce, with hop counts
• Connect through the Reticulum transport nodes of your choice
• Line wrapping on or off, for wide ASCII-art pages
• Restored tabs show their saved page instantly — no refetch over a slow link

PRIVATE BY DESIGN
No account, no tracking, no analytics. Every page travels over an encrypted Reticulum link that
only you and the node can read. Bookmarks and tabs stay on your device.

ReTiCABrwsr is built on ReTiCA, a native Swift implementation of the Reticulum Network Stack.

## What's New (first release)
First release: browse NomadNet pages over Reticulum, with tabs, bookmark folders and node discovery.

## Category
Primary: Utilities. Secondary: Reference (or Navigation — but Apple uses Navigation for maps).

## Age rating
Pages are user-generated content from an open network the app does not moderate. In the age-rating
questionnaire answer "Unrestricted Web Access: Yes" — that alone makes the rating 17+, the same as
any web browser. (Answering "No" risks rejection under guideline 1.2 / 4.7 since anyone can publish
a NomadNet page.)

## App Privacy ("nutrition label")
Data Not Collected. The app has no analytics, no accounts and no servers of its own; the only
network traffic is Reticulum traffic to the transport nodes the user configures.

## Export compliance
The app uses encryption (Reticulum links: X25519, Ed25519, AES-256-CBC, HMAC-SHA256). This is
YOUR call to make in App Store Connect — I did not set `ITSAppUsesNonExemptEncryption` in the
Info.plist. Apps that use encryption for authentication and to protect user communications
usually still need to answer the questions and may need a self-classification report.

## Still needed from you
- Support URL (required) and, optionally, a marketing URL
- Privacy policy URL (required for every app)
- Copyright line, e.g. "2026 Lithobyte"
- Review notes: tell App Review the app needs a Reticulum node to reach pages. The default
  interface (gaefu.ddns.net:4242) should work for them; give them a known-good page address such as
  64dacd09d0de0a11296763cfb404627f (STRUDEL search engine).

## Screenshots
Upload the JPEGs in `screenshots/upload/` (no alpha channel — App Store Connect rejects PNGs with
transparency, which is what the simulator produces):
`upload/iphone-6.3-1206x2622/` — iPhone 6.1"/6.3" slot (the one App Store Connect asked for; scaled from the 6.9" captures)
`upload/iphone-6.9-1320x2868/` — iPhone 6.9" slot
`upload/iphone-6.5-1284x2778/` — iPhone 6.5" slot (scaled from the 6.9" captures, 12 px trimmed below the tab bar)
`upload/ipad-13-2064x2752/`    — iPad 13" slot

The PNGs in `screenshots/iphone-6.9/` and `screenshots/ipad-13/` are the raw simulator captures.

1. STRUDEL search engine page (Micron colours and ASCII art)
2. RNS.recipes forum page
3. Tab switcher
4. Bookmarks with folders
5. Discover — live node announces
