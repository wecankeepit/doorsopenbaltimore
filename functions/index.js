/** The demo's one function: the prompt box. The pilot's own functions are in ../pilot-2025/functions and are not used. */
const { onRequest } = require('firebase-functions/v2/https');
require('firebase-admin').initializeApp();

const site = require('./wikiware/site');
exports.doorsOpenBox = onRequest(site.options, site.handler);
