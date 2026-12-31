// Where the QR code's link (/app) sends people: the one place to change it.
// Android goes to the members' site instead (index.html).
// Deploy with scripts/deploy-web.sh. The App Store's page for
// this club, from clubs/<club>/club.json (docs/live-facts.md).
import { CLUB } from "../club.js";

export const INSTALL_URL = CLUB.installUrl;
