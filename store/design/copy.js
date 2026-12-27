// The carousel's words, English and French. <b> is the heavier word of a
// headline, as in the app's "Phone down / Look up". Headlines break where the
// <br> is; the line under each wraps on its own.
const COPY = {
  en: {
    panels: [
      { title: 'A friend holds<br>the <b>key</b>',
        sub: 'Keyholder blocks your distracting apps, and someone you trust keeps the key.' },
      { title: 'Your apps<br>stay <b>shut</b>',
        sub: 'Pick the apps and websites that eat your time. Open one, and this is what you see.' },
      { title: 'Need some time?<br>Just <b>ask</b>',
        sub: 'Say how long you need. Your friend hears about it straight away.' },
      { title: 'They give it,<br>or say <b>no</b>',
        sub: 'One tap for your friend. The time only runs down while you’re in those apps.' },
      { title: 'Make room<br>to <b>focus</b>',
        sub: 'Choose the hours when everything stays shut, even if you have time left.' },
      { title: 'A little time,<br>every <b>day</b>',
        sub: 'A daily allowance to use without asking, and a widget that shows what’s left.' },
      { title: 'Hold a<br>friend’s <b>key</b>',
        sub: 'Holding a key is always free. Swap keys, and keep each other honest.' },
    ],
    // The page over a blocked app (ios/Shared/ShieldPage.swift).
    blocked: { time: '6:41', title: 'Phone down. Look up.', line: 'Sam holds the key to this app.', ask: 'Ask Sam', close: 'Close' },
  },
  fr: {
    panels: [
      { title: 'Un ami garde<br>la <b>clé</b>',
        sub: 'Keyholder bloque les apps qui vous distraient, et une personne de confiance garde la clé.' },
      { title: 'Vos apps<br>restent <b>fermées</b>',
        sub: 'Choisissez les apps et les sites qui dévorent votre temps. Voici ce qui s’affiche à leur place.' },
      { title: 'Besoin de temps ?<br><b>Demandez</b>',
        sub: 'Dites combien de temps il vous faut. Votre ami est prévenu aussitôt.' },
      { title: 'Il dit oui,<br>ou il dit <b>non</b>',
        sub: 'Un geste suffit. Le temps accordé ne compte que pendant l’utilisation de ces apps.' },
      { title: 'Place à la<br><b>concentration</b>',
        sub: 'Choisissez les heures où tout reste fermé, même s’il vous reste du temps.' },
      { title: 'Un peu de temps,<br>chaque <b>jour</b>',
        sub: 'Un quota quotidien à utiliser sans rien demander, et un widget qui montre ce qu’il en reste.' },
      { title: 'Gardez la <b>clé</b><br>d’un ami',
        sub: 'Garder une clé est toujours gratuit. Échangez vos clés, et veillez l’un sur l’autre.' },
    ],
    blocked: { time: '06:41', title: 'Téléphone posé. Tête levée.', line: 'Sam garde la clé de cette app.', ask: 'Demander à Sam', close: 'Fermer' },
  },
};
