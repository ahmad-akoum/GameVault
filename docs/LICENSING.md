# Licensing and third-party services

No open-source license is granted for original GameVault code. Public source visibility does not grant general reuse or redistribution rights. Dependencies retain their own licenses.

The Windows ZIP includes `THIRD_PARTY_NOTICES.txt` and Flutter's generated asset notices. The package ships no provider credentials, provider data, personal vault or game artwork. Screenshots use an isolated demonstration vault with fictional entries and neutral artwork placeholders.

Steam installation discovery and Steam lifetime cache reads happen locally. The app can request Steam storefront metadata and artwork and ask installed launchers to perform actions. Steam's local formats and store endpoints can change. Their availability does not establish redistribution rights for third-party data or artwork. GameVault is unaffiliated with Valve and Epic.

## HowLongToBeat and ratings

Game profiles can show estimates already saved in a user's vault. The public runtime makes no live HowLongToBeat lookups. The website's owner terms restrict automated retrieval absent express permission. This release preparation found no documented authorization for GameVault's website adapter. The project should review applicable provider permissions before enabling it in a public build. See [Ziff Davis Terms of Use](https://www.ziffdavis.com/terms-of-use).

The public runtime does not load ITAD, RAWG or IGDB credentials or start personal ratings requests. The standalone HowLongToBeat and Game Scores destinations require a separate build configuration. No provider data or API keys are supplied to a new user.
