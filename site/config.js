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
// TODO(publisher): before App Review, fill in who publishes Keyholder. It is
//   an individual, not a company: their legal name as on the App Store
//   ("Jane Doe") and the two-letter code of the country they live in ("FR").
//   They appear in the Terms of Use, the Privacy Policy and the footer; while
//   empty, those pages say "the developer of Keyholder" and leave the country
//   out. Some countries also expect a postal address for a site run as a
//   business (France: "mentions légales"); add it to the Terms if so.
window.KEYHOLDER = {
  appStoreUrl: "",
  supportEmail: "support@keyholderlock.com",
  siteUrl: "https://keyholderlock.com",
  publisher: "",
  publisherCountry: ""
};
