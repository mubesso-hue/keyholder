// The carousel's words, English and French. <b> is the heavier word of a
// headline, as in the app's "Phone down / Look up". Headlines break where the
// <br> is; the line under each wraps on its own.
const COPY = {
  en: {
    panels: [
      { title: 'A friend holds<br>the <b>key</b>',
        sub: 'Block the apps that eat your time. Only your friend can give it back.' },
      { title: 'Need an app?<br>Just <b>ask</b>',
        sub: 'Pick how long. Your keyholder hears about it straight away.' },
      { title: 'They give time,<br>or say <b>no</b>',
        sub: 'One tap. Given time only runs down while the apps are open.' },
      { title: 'Protect your<br><b>mornings</b>',
        sub: 'During focus times every blocked app stays shut, even with time left.' },
      { title: 'A little time,<br>every <b>day</b>',
        sub: 'A daily allowance, no asking needed. It waits while you focus.' },
      { title: 'Hold a<br>friend’s <b>key</b>',
        sub: 'Holding a key is always free. Swap keys and it’s a pact.' },
    ],
    // The notification Sam gets (supabase/migrations: request_unlock).
    notification: { app: 'KEYHOLDER', when: 'now', title: 'Jordan is asking for time', body: 'They are asking for 30 min.' },
    // The home screen's allowance line (HomeView).
    allowance: { label: 'Today’s allowance', value: '30 of 45 min left' },
  },
  fr: {
    panels: [
      { title: 'Un ami garde<br>la <b>clé</b>',
        sub: 'Bloquez les apps qui dévorent votre temps. Seul votre ami peut vous le rendre.' },
      { title: 'Besoin d’une app ?<br><b>Demandez</b>',
        sub: 'Choisissez la durée. Votre keyholder est prévenu aussitôt.' },
      { title: 'Il accorde du temps,<br>ou il <b>refuse</b>',
        sub: 'D’un geste. Le temps accordé ne compte que pendant l’utilisation des apps.' },
      { title: 'Protégez vos<br><b>matinées</b>',
        sub: 'Pendant une plage de concentration, les apps bloquées restent fermées.' },
      { title: 'Un peu de temps,<br>chaque <b>jour</b>',
        sub: 'Un quota quotidien, sans rien demander. Il patiente pendant la concentration.' },
      { title: 'Gardez la <b>clé</b><br>d’un ami',
        sub: 'Garder une clé est toujours gratuit. Échangez vos clés : c’est un pacte.' },
    ],
    notification: { app: 'KEYHOLDER', when: 'maintenant', title: 'Jordan demande du temps', body: 'Demande : 30 min.' },
    allowance: { label: 'Quota du jour', value: 'Encore 30 min sur 45' },
  },
};
