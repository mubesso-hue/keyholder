// Site settings, read by site.js on every page (English and French).
//
// appStoreUrl: the app's App Store address once it is public, e.g.
//   "https://apps.apple.com/app/id1234567890". While it is empty the pages
//   show "Coming soon to the App Store" instead of a download button.
// supportEmail: where people can write. Shown on Support, Privacy and Terms.
// siteUrl: the site's own address. The pages' canonical and hreflang links
//   spell it out too (search engines don't run scripts), so a new domain
//   means updating those as well.
//
// publisher, publisherCountry: who publishes Keyholder (an individual, as
//   on the App Store) and the two-letter code of the country they live in.
//   They appear in the Terms of Use, the Privacy Policy and the footer.
//
// publisherAddress, publisherSiret: would be shown on the Legal notice page
//   (/legal, /fr/legal); while empty, those lines stay hidden. Left empty on
//   purpose: the publisher does not want the address public, and this file
//   (like the repository) is public. Don't put it here.
window.KEYHOLDER = {
  appStoreUrl: "",
  supportEmail: "support@keyholderlock.com",
  siteUrl: "https://keyholderlock.com",
  publisher: "Marc Besso",
  publisherCountry: "FR",
  publisherAddress: "",
  publisherSiret: ""
};
