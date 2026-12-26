// deno test supabase/functions/_shared/push_i18n_test.ts
//
// Every sentence the migrations can write into public.notifications (as of
// 0028), each with a French rule. If a migration adds or rewords a push, add
// it here: a sentence without a rule goes out in English to French phones.

import { allowance, localizePush, opened, pushLang, translate } from "./push_i18n.ts";

const NBSP = " ";

function equal(a: unknown, b: unknown, what: string) {
  if (JSON.stringify(a) !== JSON.stringify(b)) {
    throw new Error(`${what}\n  got:  ${JSON.stringify(a)}\n  want: ${JSON.stringify(b)}`);
  }
}

// English as public._notify receives it (ASCII apostrophes, as SQL writes them).
const SENTENCES: string[] = [
  "Léa unlocked you",
  "You have 1 h 30 min. The block comes back on its own.",
  "Léa ended your block",
  "Your streak reset. Lock again whenever you want.",
  "Léa said no",
  "Your block stays on.",
  "Your lock was lifted",
  "Léa used an emergency unlock, so nobody holds your key. Lock again with a keyholder within 24 hours to keep your streak.",
  "Léa's lock has ended",
  "Their emergency unlock finished and their account is being deleted. You no longer hold their key.",
  "Their emergency unlock finished. You no longer hold their key.",
  "Your lock has ended",
  "Your emergency unlock finished. Your streak was reset.",
  "Your block ended",
  "Screen Time access was turned off, so the block was removed and your streak reset.",
  "Léa turned off Screen Time access",
  "Their block is gone and their streak reset. You held their key.",
  "Léa is asking for time",
  "They want to be unlocked.",
  "They are asking for 45 min.",
  "Léa accepted your invite",
  "They now hold your key.",
  "You now hold their key.",
  "You are in a mutual pact.",
  "Léa is keeping their account",
  "Léa cancelled their emergency unlock",
  "Their lock continues, and so does their streak.",
  "Léa is still waiting",
  "They asked for time an hour ago. Open Keyholder to answer.",
  "Léa said no to more allowance",
  "You have no daily allowance.",
  "It stays at 30 min a day.",
  "Léa approved your allowance",
  "It's now 30 min on weekdays, 1 h at weekends.",
  "Léa approved your app change",
  "Léa said no to your app change",
  "Your apps are updated.",
  "Your blocked apps stay as they were.",
  // 0026: websites.
  "Léa wants to change their blocked websites",
  "Léa wants to change their blocked apps and websites",
  "Léa approved your website change",
  "Léa said no to your app and website change",
  "Your websites are updated.",
  "Your blocked apps and websites stay as they were.",
  "They are asking to unblock 1 website.",
  "They are asking to unblock 3 apps, 1 category and 2 websites.",
  "They are asking to keep 1 more app open and unblock 2 websites.",
  "Keyholder was removed from Léa's phone",
  "Their lock has ended and their streak was reset. You held their key.",
  "Léa no longer holds your key",
  "Léa removed you as keyholder",
  "Nothing is blocked right now.",
  "Léa gave you 2 h",
  "Your apps are open. It only counts down while you're using them.",
  "Added to the time you're using now.",
  "Your apps open at 17:00, after your focus time.",
  "It's yours from 09:30, after your focus time. It only counts down while you're using your apps.",
  "You have 1 h 30 min from 17:00, after your focus time.",
  "Your apps are open now. Lock again any time to keep the rest for later.",
  "Léa changed your daily allowance",
  "Your daily allowance is off.",
  "Your block was lifted",
  "Léa deleted their account, so nobody holds your key. Lock again with a new keyholder within 24 hours to keep your streak.",
  "Léa no longer holds your key",
  "They deleted their account. Invite someone else to hold your key.",
  "Léa deleted their account",
  "You no longer hold their key.",
  "Léa is deleting their account",
  "Their lock ends in 48 hours, then their account is deleted. You can unlock them sooner.",
  "Their lock ends when their emergency unlock finishes, then their account is deleted. You can unlock them sooner.",
  "Léa wants a bigger daily allowance",
  "They are asking for 1 h a day.",
  "From 30 min to 1 h a day.",
  "They are asking for up to 1 h a day, set day by day. Now: 30 min a day.",
  "Léa wants to change their blocked apps",
  "They are asking to keep 2 more apps and 1 more category open.",
  "They are asking to unblock 1 app.",
  "Léa locked their phone",
  "You hold the key. Everything is blocked except 3 apps.",
  "You hold the key. 4 apps, 2 categories.",
  "Léa started an emergency unlock",
  "Their lock ends in 24 hours unless you unlock them sooner.",
  // 0023: Keyholder Plus ended during a lock.
  "Keyholder Plus has ended",
  "Your lock ends in 24 hours. Renew Keyholder Plus to keep it.",
  "Léa's lock is ending",
  "Their Keyholder Plus ended. Their lock ends in 48 hours unless they renew it.",
  "Your lock continues",
  "Keyholder Plus is active again.",
  "Léa renewed Keyholder Plus",
  "Your Keyholder Plus ended, so your lock did too. Renew it to lock again.",
  "Their Keyholder Plus ended. You still hold their key.",
  // 0024: given time ends at midnight.
  "Your apps are open until midnight. It only counts down while you're using them.",
  "Your apps are open now. Lock again any time to keep the rest until midnight.",
  // 0028: switching keyholders.
  "Léa would like to switch keyholders",
  "They'd choose someone new. You keep their key until then.",
  "Léa said yes to the switch",
  "Choose who's next. Léa keeps your key until someone accepts.",
  "Léa said no to the switch",
  "Ask again, or use the emergency unlock.",
  "Léa wants to stop holding your key",
  "Choose who's next. Léa keeps it until someone accepts.",
  "Léa has your key now",
  "Your lock and your streak continue.",
  "You can lock whenever you want.",
  "You no longer hold Léa's key",
  "Someone new has it now. Thank you for keeping it safe.",
  // 0029: a switch has a deadline.
  "You have 7 days to choose who's next. Léa keeps your key until someone accepts.",
  "Choose who's next within 7 days, or your lock ends. Léa keeps it until someone accepts.",
  "One day left to switch",
  "Choose who's next by tomorrow, or you'll have to ask Léa again.",
  "Nobody has accepted your invite yet. If nobody does by tomorrow, you'll have to ask Léa again.",
  "Your lock ends tomorrow",
  "Léa is letting go of your key. Choose who's next to stay locked.",
  "Léa is letting go of your key. Nobody has accepted your invite yet.",
  "The switch ran out",
  "Nobody accepted in 7 days. Léa still has your key.",
  "Your lock has ended",
  "Nobody took your key in 7 days. Lock again within 24 hours to keep your streak.",
  "Nobody else took it in 7 days, so their lock has ended.",
  "Nobody else took it in 7 days.",
];

Deno.test("every English push sentence has French", () => {
  const missing = SENTENCES.filter((s) => translate(s) === null);
  equal(missing, [], "sentences without a French rule");
});

Deno.test("French keeps the names, durations and numbers", () => {
  for (const s of SENTENCES) {
    const fr = translate(s)!;
    if (s.includes("Léa")) equal(fr.includes("Léa"), true, `name kept: ${s} -> ${fr}`);
    for (const n of s.match(/\d+/g) ?? []) equal(fr.includes(n), true, `number ${n} kept: ${s} -> ${fr}`);
    equal(/[A-Za-z]+ (you|your|their|they)\b/.test(fr), false, `no English left: ${fr}`);
  }
});

Deno.test("specific French", () => {
  equal(translate("Léa said no to more allowance"), "Léa a refusé d’augmenter votre quota", "said no to more allowance beats said no");
  equal(translate("Someone's lock has ended"), "Le verrouillage de quelqu’un a pris fin", "default name");
  equal(translate("Someone is asking for time"), "Quelqu’un demande du temps", "default name as subject");
  equal(translate("They are asking for up to 1 h a day, set day by day. Now: 30 min a day."),
    `Demande${NBSP}: jusqu’à 1 h par jour, réglé jour par jour. Actuellement${NBSP}: 30 min par jour.`, "allowance request");
  equal(translate("You hold the key. Everything is blocked except 1 app."),
    "Vous gardez la clé. Tout est verrouillé sauf 1 app.", "summary singular");
  equal(translate("Léa’s lock has ended"), "Le verrouillage de Léa a pris fin", "typographic apostrophe too");
  equal(translate("You have 30 min from 17:00, after your focus time."),
    "Vous avez 30 min à partir de 17:00, après votre plage de concentration.", "time after focus");
  equal(translate("It’s yours from 09:30, after your focus time. It only counts down while you’re using your apps."),
    "Ce temps est à vous à partir de 09:30, après votre plage de concentration. Il ne s’écoule que pendant que vous utilisez vos apps.",
    "counted time after focus, typographic apostrophes");
  equal(translate("Someone's lock is ending"), "Le verrouillage de quelqu’un va prendre fin", "ending, default name");
  equal(translate("Léa's lock is ending"), "Le verrouillage de Léa va prendre fin", "ending is not ended");
  equal(translate("Léa said no to the switch"), "Léa a refusé le changement", "the switch, not a no to time");
  equal(translate("You no longer hold Someone's key"), "Vous ne gardez plus la clé de quelqu’un", "whose key, default name");
  equal(translate("Choose who's next. Léa keeps it until someone accepts."),
    "Choisissez à qui confier votre clé. Léa la garde jusqu’à ce que quelqu’un accepte.", "handed back");
  equal(translate("Choose who's next by tomorrow, or you'll have to ask Someone again."),
    "Choisissez à qui confier votre clé d’ici demain, sinon il faudra redemander à quelqu’un.", "asked again, default name");
  equal(translate("Nobody accepted in 7 days. Léa still has your key."),
    `Personne n’a accepté en 7${NBSP}jours. Léa a toujours votre clé.`, "ran out");
  equal(translate("An English sentence nobody wrote a rule for."), null, "unknown stays null");
});

Deno.test("allowance and app-change phrases", () => {
  equal(allowance("off"), "désactivé", "off");
  equal(allowance("45 min a day"), "45 min par jour", "every day");
  equal(allowance("none on weekdays, 2 h at weekends"), "rien en semaine, 2 h le week-end", "weekdays/weekends");
  equal(allowance("1 h 30 min"), "1 h 30 min", "bare duration");
  equal(opened("keep 1 more app open"), "Demande à laisser 1 app de plus ouverte.", "keep one");
  equal(opened("unblock 2 apps and 1 category"), "Demande à ouvrir 2 apps et 1 catégorie.", "unblock");
  equal(opened("something else"), null, "unknown");
  equal(opened("unblock 1 website"), "Demande à ouvrir 1 site.", "one website");
  equal(opened("unblock 3 apps, 1 category and 2 websites"), "Demande à ouvrir 3 apps, 1 catégorie et 2 sites.", "three kinds");
  equal(opened("keep 1 more app open and unblock 2 websites"),
    "Demande à laisser 1 app de plus ouverte et à ouvrir 2 sites.", "keep and unblock");
  equal(opened("keep 2 more apps and 1 more category open and unblock 1 website"),
    "Demande à laisser 2 apps de plus et 1 catégorie de plus ouvertes et à ouvrir 1 site.", "keep two kinds and unblock");
  equal(translate("Léa wants to change their blocked websites"), "Léa veut modifier ses sites verrouillés", "websites title");
  equal(translate("Léa wants to change their blocked apps and websites"), "Léa veut modifier ses apps et sites verrouillés", "both title");
  equal(translate("Léa wants to change their blocked apps"), "Léa veut modifier ses apps verrouillées", "apps title unchanged");
  equal(translate("Léa approved your website change"), "Léa a approuvé votre changement de sites", "website approved");
  equal(translate("Léa said no to your app and website change"), "Léa a refusé votre changement d’apps et de sites", "both refused");
  equal(translate("Léa said no to your app change"), "Léa a refusé votre changement d’apps", "apps refused unchanged");
  equal(translate("Your websites are updated."), "Vos sites sont à jour.", "websites updated");
  equal(translate("Your blocked apps and websites stay as they were."), "Vos apps et sites verrouillés restent les mêmes.", "both stay");
});

Deno.test("language selection", () => {
  equal(pushLang("fr"), "fr", "fr");
  equal(pushLang("en"), "en", "en");
  equal(pushLang(null), "en", "missing");
  equal(pushLang("de"), "en", "unsupported");
  const text = { title: "Léa said no", body: "Your block stays on." };
  equal(localizePush(text, "en"), text, "English untouched");
  equal(localizePush(text, "fr"), { title: "Léa a refusé", body: "Votre verrouillage continue." }, "French");
  equal(localizePush({ title: "New thing", body: "Your block stays on." }, "fr"),
    { title: "New thing", body: "Votre verrouillage continue." }, "unknown title stays English");
});
