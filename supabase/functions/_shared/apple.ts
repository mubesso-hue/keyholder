// Shared by apple-link and delete-account. (The App Store signature checks
// that lived here went with StoreKit; RevenueCat checks purchases now.)

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
