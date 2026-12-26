// French for push notifications.
//
// The database writes every notification in English (public._notify, called
// from about thirty functions). Rather than rewrite each of them, send-push
// translates at delivery time, per device: the app reports the language its
// screens are in (devices.lang, set by register_device), and a device in
// French gets the French below. Each rule matches one English sentence the
// database can produce, with the variable parts (names, durations, the
// allowance, app counts) captured. Anything without a rule is sent in
// English, so a new English message never breaks delivery; the test file
// lists every sentence the migrations produce today.

export type PushLang = "en" | "fr";

export function pushLang(value: unknown): PushLang {
  return value === "fr" ? "fr" : "en";
}

export interface PushText {
  title: string;
  body: string;
}

export function localizePush(text: PushText, lang: PushLang): PushText {
  if (lang === "en") return text;
  return { title: translate(text.title) ?? text.title, body: translate(text.body) ?? text.body };
}

/** French for one English sentence, or null when there is no rule for it. */
export function translate(english: string): string | null {
  for (const [pattern, render] of RULES) {
    const m = english.match(pattern);
    if (m) return render(...m.slice(1));
  }
  return null;
}

// The default display name (handle_new_user) is "Someone".
function who(name: string): string {
  return name === "Someone" ? "Quelqu’un" : name;
}

// "Le verrouillage de Quelqu’un" reads badly; "de quelqu’un" is right.
function ofWho(name: string): string {
  return name === "Someone" ? "de quelqu’un" : `de ${name}`;
}

// After "à": "à Léa", "à quelqu’un".
function toWho(name: string): string {
  return name === "Someone" ? "quelqu’un" : name;
}

// public._fmt_minutes: "45 min", "2 h", "1 h 30 min". Same in French.
function minutes(s: string): string {
  return s;
}

// public._fmt_allowance:
//   "off" | "<m> a day" | "<m|none> on weekdays, <m|none> at weekends" |
//   "up to <m> a day, set day by day"
export function allowance(s: string): string {
  if (s === "off") return "désactivé";
  let m = s.match(/^up to (.+) a day, set day by day$/);
  if (m) return `jusqu’à ${minutes(m[1])} par jour, réglé jour par jour`;
  m = s.match(/^(.+) on weekdays, (.+) at weekends$/);
  if (m) return `${noneOr(m[1])} en semaine, ${noneOr(m[2])} le week-end`;
  m = s.match(/^(.+) a day$/);
  if (m) return `${minutes(m[1])} par jour`;
  return minutes(s);
}

function noneOr(s: string): string {
  return s === "none" ? "rien" : minutes(s);
}

function count(n: string, one: string, many: string): string {
  return `${n} ${Number(n) <= 1 ? one : many}`;
}

// public._fmt_opened: "keep 2 more apps and 1 more category open",
// "unblock 1 app and 2 categories", "unblock 3 apps, 1 category and 2 websites",
// "keep 1 more app open and unblock 2 websites" (0026).
export function opened(s: string): string | null {
  let m = s.match(/^keep (.+) open and unblock (.+)$/);
  if (m) {
    const keep = things(m[1]), open = things(m[2]);
    return keep && open ? `Demande à laisser ${keep} ${keptOpen(m[1])} et à ouvrir ${open}.` : null;
  }
  m = s.match(/^keep (.+) open$/);
  if (m) {
    const keep = things(m[1]);
    return keep ? `Demande à laisser ${keep} ${keptOpen(m[1])}.` : null;
  }
  m = s.match(/^unblock (.+)$/);
  if (m) {
    const open = things(m[1]);
    return open ? `Demande à ouvrir ${open}.` : null;
  }
  return null;
}

// "2 more apps and 1 more category" → "2 apps de plus et 1 catégorie de plus".
function things(what: string): string | null {
  const parts = what.split(/, | and /).map((p) => {
    const m = p.match(/^(\d+) (more )?(app|apps|category|categories|website|websites)$/);
    if (!m) return null;
    const noun = m[3].startsWith("app")
      ? count(m[1], "app", "apps")
      : m[3].startsWith("categor")
      ? count(m[1], "catégorie", "catégories")
      : count(m[1], "site", "sites");
    return m[2] ? `${noun} de plus` : noun;
  });
  if (parts.some((p) => p === null)) return null;
  return parts.length > 2
    ? `${parts.slice(0, -1).join(", ")} et ${parts[parts.length - 1]}`
    : parts.join(" et ");
}

// Apps and categories are feminine.
function keptOpen(what: string): string {
  const total = what.match(/\d+/g)!.reduce((a, b) => a + Number(b), 0);
  return total <= 1 ? "ouverte" : "ouvertes";
}

// "app" / "website" / "app and website" changes (0026).
function changeOf(kind: string): string {
  return kind === "website" ? "de sites" : kind === "app and website" ? "d’apps et de sites" : "d’apps";
}

function blocked(kind: string): string {
  return kind === "websites" ? "sites verrouillés" : kind === "apps and websites" ? "apps et sites verrouillés" : "apps verrouillées";
}

function kinds(kind: string): string {
  return kind === "websites" ? "sites" : kind === "apps and websites" ? "apps et sites" : "apps";
}

// start_block: "Everything is blocked except 3 apps." | "4 apps, 2 categories."
function blockSummary(s: string): string | null {
  let m = s.match(/^Everything is blocked except (\d+) apps?\.$/);
  if (m) return `Tout est verrouillé sauf ${count(m[1], "app", "apps")}.`;
  m = s.match(/^(\d+) apps, (\d+) categories\.$/);
  if (m) return `${count(m[1], "app", "apps")}, ${count(m[2], "catégorie", "catégories")}.`;
  return null;
}

const NBSP = "\u00a0";
const AP = "(?:'|’)"; // the database writes ASCII apostrophes; accept both

type Rule = [RegExp, (...groups: string[]) => string];

function exact(english: string, french: string): Rule {
  const escaped = english.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/'/g, AP);
  return [new RegExp(`^${escaped}$`), () => french];
}

function rx(source: string): RegExp {
  return new RegExp(`^${source.replace(/'/g, AP)}$`);
}

const RULES: Rule[] = [
  // ---- titles: someone did something ---------------------------------------
  [rx("(.+) unlocked you"), (n) => `${who(n)} a levé votre verrouillage`],
  [rx("(.+) ended your block"), (n) => `${who(n)} a mis fin à votre verrouillage`],
  [rx("(.+) said no to more allowance"), (n) => `${who(n)} a refusé d’augmenter votre quota`],
  [rx("(.+) said no to your (app|website|app and website) change"), (n, k) => `${who(n)} a refusé votre changement ${changeOf(k)}`],
  [rx("(.+) said no"), (n) => `${who(n)} a refusé`],
  [rx("(.+)'s lock has ended"), (n) => `Le verrouillage ${ofWho(n)} a pris fin`],
  [rx("(.+) turned off Screen Time access"), (n) => `${who(n)} a désactivé l’accès à Temps d’écran`],
  [rx("(.+) is asking for time"), (n) => `${who(n)} demande du temps`],
  [rx("(.+) accepted your invite"), (n) => `${who(n)} a accepté votre invitation`],
  [rx("(.+) is keeping their account"), (n) => `${who(n)} garde son compte`],
  [rx("(.+) cancelled their emergency unlock"), (n) => `${who(n)} a annulé son déverrouillage d’urgence`],
  [rx("(.+) is still waiting"), (n) => `${who(n)} attend toujours`],
  [rx("(.+) approved your allowance"), (n) => `${who(n)} a approuvé votre quota`],
  [rx("(.+) approved your (app|website|app and website) change"), (n, k) => `${who(n)} a approuvé votre changement ${changeOf(k)}`],
  [rx("Keyholder was removed from (.+)'s phone"), (n) => `Keyholder a été supprimé du téléphone ${ofWho(n)}`],
  [rx("(.+) no longer holds your key"), (n) => `${who(n)} ne garde plus votre clé`],
  [rx("(.+) removed you as keyholder"), (n) => `Vous n’êtes plus le keyholder ${ofWho(n)}`],
  [rx("(.+) gave you (\\d+ h \\d+ min|\\d+ h|\\d+ min)"), (n, d) => `${who(n)} vous a accordé ${minutes(d)}`],
  [rx("(.+) changed your daily allowance"), (n) => `${who(n)} a modifié votre quota quotidien`],
  [rx("(.+) deleted their account"), (n) => `${who(n)} a supprimé son compte`],
  [rx("(.+) is deleting their account"), (n) => `${who(n)} supprime son compte`],
  [rx("(.+) wants a bigger daily allowance"), (n) => `${who(n)} demande un quota quotidien plus grand`],
  [rx("(.+) wants to change their blocked (apps|websites|apps and websites)"), (n, k) => `${who(n)} veut modifier ses ${blocked(k)}`],
  [rx("(.+) locked their phone"), (n) => `${who(n)} a verrouillé son téléphone`],
  [rx("(.+) started an emergency unlock"), (n) => `${who(n)} a lancé un déverrouillage d’urgence`],
  // Keyholder Plus ended during a lock (migration 0023).
  [rx("(.+)'s lock is ending"), (n) => `Le verrouillage ${ofWho(n)} va prendre fin`],
  [rx("(.+) renewed Keyholder Plus"), (n) => `${who(n)} a renouvelé Keyholder Plus`],
  // Switching keyholders (migration 0028).
  [rx("(.+) would like to switch keyholders"), (n) => `${who(n)} aimerait changer de keyholder`],
  [rx("(.+) said yes to the switch"), (n) => `${who(n)} a accepté le changement`],
  [rx("(.+) said no to the switch"), (n) => `${who(n)} a refusé le changement`],
  [rx("(.+) wants to stop holding your key"), (n) => `${who(n)} ne souhaite plus garder votre clé`],
  [rx("(.+) has your key now"), (n) => `${who(n)} garde désormais votre clé`],
  [rx("You no longer hold (.+)'s key"), (n) => `Vous ne gardez plus la clé ${ofWho(n)}`],

  // ---- titles without a name -------------------------------------------------
  // A switch has a deadline (migration 0029).
  exact("One day left to switch", "Plus qu’un jour pour changer de keyholder"),
  exact("Your lock ends tomorrow", "Votre verrouillage prend fin demain"),
  exact("The switch ran out", "Le délai pour changer est écoulé"),
  exact("Your lock was lifted", "Votre verrouillage a été levé"),
  exact("Your block was lifted", "Votre verrouillage a été levé"),
  exact("Your lock has ended", "Votre verrouillage a pris fin"),
  exact("Your block ended", "Votre verrouillage a pris fin"),
  exact("Keyholder Plus has ended", "Keyholder Plus a pris fin"),
  exact("Your lock continues", "Votre verrouillage continue"),

  // ---- bodies ------------------------------------------------------------------
  [rx("You have (.+)\\. The block comes back on its own\\."),
    (d) => `Vous avez ${minutes(d)}. Le verrouillage reviendra tout seul.`],
  exact("Your streak reset. Lock again whenever you want.",
    "Votre série repart de zéro. Verrouillez de nouveau quand vous voulez."),
  exact("Your block stays on.", "Votre verrouillage continue."),
  [rx("(.+) used an emergency unlock, so nobody holds your key\\. Lock again with a keyholder within 24 hours to keep your streak\\."),
    (n) => `${who(n)} a utilisé un déverrouillage d’urgence${NBSP}: plus personne ne garde votre clé. Verrouillez de nouveau avec un keyholder dans les 24${NBSP}heures pour garder votre série.`],
  exact("Their emergency unlock finished and their account is being deleted. You no longer hold their key.",
    "Son déverrouillage d’urgence est terminé et son compte est en cours de suppression. Vous ne gardez plus sa clé."),
  exact("Their emergency unlock finished. You no longer hold their key.",
    "Son déverrouillage d’urgence est terminé. Vous ne gardez plus sa clé."),
  exact("Your emergency unlock finished. Your streak was reset.",
    "Votre déverrouillage d’urgence est terminé. Votre série repart de zéro."),
  exact("Screen Time access was turned off, so the block was removed and your streak reset.",
    `L’accès à Temps d’écran a été désactivé${NBSP}: le verrouillage a été retiré et votre série repart de zéro.`),
  exact("Their block is gone and their streak reset. You held their key.",
    "Son verrouillage a pris fin et sa série repart de zéro. Vous gardiez sa clé."),
  exact("They want to be unlocked.", "Demande la levée du verrouillage."),
  [rx("They are asking for (.+)\\. Now: (.+)\\."),
    (a, b) => `Demande${NBSP}: ${allowance(a)}. Actuellement${NBSP}: ${allowance(b)}.`],
  [rx("They are asking for (.+)\\."), (a) => `Demande${NBSP}: ${allowance(a)}.`],
  exact("They now hold your key.", "Votre clé est désormais entre ses mains."),
  exact("You now hold their key.", "Vous gardez désormais sa clé."),
  exact("You are in a mutual pact.", "Vous formez désormais un pacte."),
  exact("Their lock continues, and so does their streak.", "Son verrouillage continue, et sa série aussi."),
  exact("They asked for time an hour ago. Open Keyholder to answer.",
    "La demande date d’il y a une heure. Ouvrez Keyholder pour répondre."),
  exact("You have no daily allowance.", "Vous n’avez pas de quota quotidien."),
  [rx("It stays at (.+)\\."), (a) => `Quota inchangé${NBSP}: ${allowance(a)}.`],
  [rx("It's now (.+)\\."), (a) => `Nouveau quota${NBSP}: ${allowance(a)}.`],
  [rx("Your (apps|websites|apps and websites) are updated\\."), (k) => `Vos ${kinds(k)} sont à jour.`],
  [rx("Your blocked (apps|websites|apps and websites) stay as they were\\."), (k) => `Vos ${blocked(k)} restent les mêmes.`],
  exact("Their lock has ended and their streak was reset. You held their key.",
    "Son verrouillage a pris fin et sa série repart de zéro. Vous gardiez sa clé."),
  exact("Nothing is blocked right now.", "Rien n’est verrouillé pour le moment."),
  exact("Your apps are open. It only counts down while you're using them.",
    "Vos apps sont ouvertes. Le temps ne s’écoule que pendant que vous les utilisez."),
  // Given time ends at midnight (migration 0024).
  exact("Your apps are open until midnight. It only counts down while you're using them.",
    "Vos apps sont ouvertes jusqu’à minuit. Le temps ne s’écoule que pendant que vous les utilisez."),
  exact("Your apps are open now. Lock again any time to keep the rest until midnight.",
    "Vos apps sont ouvertes. Reverrouillez à tout moment pour garder le reste jusqu’à minuit."),
  exact("Added to the time you're using now.", "Ajouté au temps que vous utilisez en ce moment."),
  // Focus times (migration 0021): time given during focus starts when it ends.
  [rx("Your apps open at (\\d{2}:\\d{2}), after your focus time\\."),
    (t) => `Vos apps s’ouvriront à ${t}, après votre plage de concentration.`],
  [rx("It's yours from (\\d{2}:\\d{2}), after your focus time\\. It only counts down while you're using your apps\\."),
    (t) => `Ce temps est à vous à partir de ${t}, après votre plage de concentration. Il ne s’écoule que pendant que vous utilisez vos apps.`],
  [rx("You have (.+) from (\\d{2}:\\d{2}), after your focus time\\."),
    (d, t) => `Vous avez ${minutes(d)} à partir de ${t}, après votre plage de concentration.`],
  exact("Your apps are open now. Lock again any time to keep the rest for later.",
    "Vos apps sont ouvertes. Reverrouillez à tout moment pour garder le reste pour plus tard."),
  exact("Your daily allowance is off.", "Votre quota quotidien est désactivé."),
  [rx("(.+) deleted their account, so nobody holds your key\\. Lock again with a new keyholder within 24 hours to keep your streak\\."),
    (n) => `${who(n)} a supprimé son compte${NBSP}: plus personne ne garde votre clé. Verrouillez de nouveau avec un nouveau keyholder dans les 24${NBSP}heures pour garder votre série.`],
  exact("They deleted their account. Invite someone else to hold your key.",
    "Cette personne a supprimé son compte. Invitez quelqu’un d’autre à garder votre clé."),
  exact("You no longer hold their key.", "Vous ne gardez plus sa clé."),
  [rx("Their lock ends in (\\d+) hours, then their account is deleted\\. You can unlock them sooner\\."),
    (h) => `Son verrouillage prend fin dans ${h}${NBSP}heures, puis son compte sera supprimé. Vous pouvez le lever avant.`],
  exact("Their lock ends when their emergency unlock finishes, then their account is deleted. You can unlock them sooner.",
    "Son verrouillage prend fin avec son déverrouillage d’urgence, puis son compte sera supprimé. Vous pouvez le lever avant."),
  [rx("From (.+) to (.+) a day\\."), (a, b) => `De ${minutes(a)} à ${minutes(b)} par jour.`],
  [rx("They are asking to (.+)\\."), (what) => opened(what) ?? `Demande un changement d’apps.`],
  [rx("You hold the key\\. (.+)"), (s) => `Vous gardez la clé. ${blockSummary(s) ?? ""}`.trim()],
  // Keyholder Plus ended during a lock (migration 0023).
  [rx("Your lock ends in (\\d+) hours\\. Renew Keyholder Plus to keep it\\."),
    (h) => `Votre verrouillage prend fin dans ${h}${NBSP}heures. Renouvelez Keyholder Plus pour le garder.`],
  [rx("Their Keyholder Plus ended\\. Their lock ends in (\\d+) hours unless they renew it\\."),
    (h) => `Son Keyholder Plus a pris fin. Son verrouillage prend fin dans ${h}${NBSP}heures, sauf renouvellement.`],
  exact("Keyholder Plus is active again.", "Keyholder Plus est de nouveau actif."),
  exact("Your Keyholder Plus ended, so your lock did too. Renew it to lock again.",
    "Votre Keyholder Plus a pris fin, et votre verrouillage aussi. Renouvelez-le pour verrouiller de nouveau."),
  exact("Their Keyholder Plus ended. You still hold their key.",
    "Son Keyholder Plus a pris fin. Vous gardez toujours sa clé."),
  [rx("Their lock ends in (\\d+) hours unless you unlock them sooner\\."),
    (h) => `Son verrouillage prend fin dans ${h}${NBSP}heures, sauf si vous le levez avant.`],
  // Switching keyholders (migration 0028).
  exact("They'd choose someone new. You keep their key until then.",
    "Vous gardez sa clé jusqu’à ce que quelqu’un d’autre l’accepte."),
  [rx("Choose who's next\\. (.+) keeps (?:your key|it) until someone accepts\\."),
    (n) => `Choisissez à qui confier votre clé. ${who(n)} la garde jusqu’à ce que quelqu’un accepte.`],
  // ... with a deadline (migration 0029).
  [rx("You have 7 days to choose who's next\\. (.+) keeps your key until someone accepts\\."),
    (n) => `Vous avez 7${NBSP}jours pour choisir à qui confier votre clé. ${who(n)} la garde jusqu’à ce que quelqu’un accepte.`],
  [rx("Choose who's next within 7 days, or your lock ends\\. (.+) keeps it until someone accepts\\."),
    (n) => `Confiez votre clé à quelqu’un d’autre dans les 7${NBSP}jours, sinon votre verrouillage prendra fin. ${who(n)} la garde jusqu’à ce que quelqu’un accepte.`],
  [rx("Choose who's next by tomorrow, or you'll have to ask (.+) again\\."),
    (n) => `Choisissez à qui confier votre clé d’ici demain, sinon il faudra redemander à ${toWho(n)}.`],
  [rx("Nobody has accepted your invite yet\\. If nobody does by tomorrow, you'll have to ask (.+) again\\."),
    (n) => `Personne n’a encore accepté votre invitation. Sans réponse d’ici demain, il faudra redemander à ${toWho(n)}.`],
  [rx("(.+) is letting go of your key\\. Choose who's next to stay locked\\."),
    (n) => `${who(n)} ne gardera plus votre clé. Confiez-la à quelqu’un d’autre pour rester verrouillé.`],
  [rx("(.+) is letting go of your key\\. Nobody has accepted your invite yet\\."),
    (n) => `${who(n)} ne gardera plus votre clé. Personne n’a encore accepté votre invitation.`],
  [rx("Nobody accepted in 7 days\\. (.+) still has your key\\."),
    (n) => `Personne n’a accepté en 7${NBSP}jours. ${who(n)} a toujours votre clé.`],
  exact("Nobody took your key in 7 days. Lock again within 24 hours to keep your streak.",
    `Personne n’a pris votre clé en 7${NBSP}jours. Verrouillez de nouveau dans les 24${NBSP}heures pour garder votre série.`),
  exact("Nobody else took it in 7 days, so their lock has ended.",
    `Personne d’autre ne l’a prise en 7${NBSP}jours${NBSP}: son verrouillage a pris fin.`),
  exact("Nobody else took it in 7 days.", `Personne d’autre ne l’a prise en 7${NBSP}jours.`),
  exact("Ask again, or use the emergency unlock.", "Demandez de nouveau, ou utilisez le déverrouillage d’urgence."),
  exact("Your lock and your streak continue.", "Votre verrouillage et votre série continuent."),
  exact("You can lock whenever you want.", "Vous pouvez verrouiller quand vous voulez."),
  exact("Someone new has it now. Thank you for keeping it safe.",
    "Quelqu’un d’autre l’a maintenant. Merci d’en avoir pris soin."),
];
