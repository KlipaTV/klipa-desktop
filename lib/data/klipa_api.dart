/// Host of Klipa's backend (sync, pairing relay, playlist relay).
///
/// Since 2026-12-11 the backend answers on its own name, so klipa.tv (the
/// website) can sit behind a CDN without the app depending on it. klipa.tv
/// still serves the same routes for older builds; links meant for a browser
/// (pairing pages, the website) stay on klipa.tv.
const String klipaApiHost = 'api.klipa.tv';
