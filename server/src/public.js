const contact = '<a href="mailto:immarcus.f@gmail.com">immarcus.f@gmail.com</a>';
const pages = {
  '/support': ['vvhisper Support', `
    <h2>Set up your keyboard</h2>
    <p>Open Settings → General → Keyboard → Keyboards → Add New Keyboard and select vvhisper. Switch keyboards using the globe key. Try typing in the Keyboard Playground in vvhisper.</p>
    <h2>Dictate</h2>
    <p>In iOS Keyboard settings, tap vvhisper and allow Full Access. Open vvhisper → Voice Access, review cloud processing and allow microphone access. Hold a letter key to speak and release to finish. If dictation is unavailable, check your connection and microphone permissions, then reopen vvhisper. Some apps and secure fields disallow custom keyboards.</p>
    <h2>Free plan and Pro</h2>
    <p>Typing is free. The weekly allowance of 500 dictation units resets Monday at midnight Beijing time. Each Chinese character, English word or number counts once. Pro removes this weekly limit. For a missing purchase, open vvhisper Pro and restore purchases with the original Apple Account. To cancel, open iOS Settings → your name → Subscriptions.</p>
    <h2>Contact Haolin Fei</h2><p>Email ${contact} with your device model, iOS version and a description of the issue. Please omit voice recordings, private text, passwords and keys.</p><a href="/privacy">Privacy Policy</a>`],
  '/privacy': ['vvhisper Privacy Policy', `
    <p>Effective January 1, 2027 · Haolin Fei · iPhone and iPad</p>
    <h2>Keyboard and local data</h2>
    <p>Ordinary typing does not require cloud dictation. The keyboard processes keystrokes and suggestions on your device. Settings, learned words, snippets, dictionary entries and recent dictation may be stored on your device. Clipboard features can read copied items when enabled. If you export or link a profile, its contents may be stored by the file service you choose. Keep those files private.</p>
    <h2>Optional cloud dictation</h2>
    <p>With your permission, the keyboard uses the microphone while you dictate. Audio is sent to Volcengine Seed for speech recognition. Polishing and translation can send recognized text, dictionary entries and language preferences to Volcengine Ark. These services process data to return text and may operate in China. Requests may pass through the vvhisper service on Cloudflare. Network providers receive technical information such as IP addresses. The vvhisper quota database does not store recordings, transcripts or dictionary entries. Provider processing and legally required retention may apply. We cannot guarantee zero retention by third parties.</p>
    <h2>Subscription and fraud prevention</h2>
    <p>Apple processes purchases. We use App Attest, installation identifiers and signed Apple app and subscription records to verify access, prevent misuse and apply the free allowance across devices. The service stores pseudonymous account and device links, entitlement expiry, request times and usage counts. On completion, the quota service discards the individual request record and keeps only a weekly total for free dictation. It does not retain Pro word counts. Unresolved free requests and totals are cleared at weekly rollover. Security counters and authentication records have separate lifetimes. Account and device links persist to enforce usage limits and restore access. We do not sell this data or use it for ad tracking.</p>
    <h2>Your choices</h2>
    <p>Turn off cloud dictation in Voice Access or revoke microphone and Full Access permissions in iOS Settings. You can delete local data by removing the app and separately deleting exported files. Deleting the app does not cancel a subscription. Manage subscriptions in Apple Account settings.</p>
    <p>For privacy questions, access, correction or deletion requests, contact Haolin Fei at ${contact}. We may ask you to verify ownership. Do not send passwords, recordings or private transcripts.</p><a href="/support">Support</a>`]
};

export function publicPage(path) {
  if (!Object.hasOwn(pages, path)) return null;
  const [title, body] = pages[path];
  return new Response(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
    <style>body{font:17px/1.6 system-ui;max-width:42rem;margin:5vh auto;padding:0 6vw 5vh;color:#18283a}h1,h2{line-height:1.2}h2{font-size:1.25rem;margin-top:2rem}a{color:#0560ae}</style>
    <main><h1>${title}</h1>${body}</main></html>`, {headers: {'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'"}});
}
