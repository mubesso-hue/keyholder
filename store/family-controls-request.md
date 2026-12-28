# Apple's permission for the notification helper

Request **Family Controls (Distribution)** for one more id, at
developer.apple.com/contact/request/family-controls-distribution (sign in with
the developer account). The id is created by the first build that has the
helper, build 40, so send this after it. The app and its Screen Time extensions
already have theirs. If the form asks something not covered here, stop there.

**App:** Keyholder, Apple ID 6829278184

**Bundle ID:** `com.keyholder.app.notification`

**What the app does and why this extension needs it:**

> Keyholder helps an adult limit their own use of distracting apps. They choose
> which apps to block on their own iPhone, and a person they trust, their
> "keyholder", can give them some time. Our app and its Screen Time extensions
> already have Family Controls (Distribution).
>
> This request is for our notification service extension. When the keyholder
> gives time, the phone receives a push notification. The extension would
> use ManagedSettings to remove the shield for that time, and DeviceActivity to
> put it back when the time is used up. Without the entitlement, someone who was
> given time still finds their apps blocked and has to open them by hand,
> because iOS doesn't always start an app in the background for a push.
>
> The extension only acts on the choice the person made on their own device,
> with individual authorization. It doesn't read which apps they use, and it
> sends no Screen Time data anywhere.

Once Apple agrees: turn Family Controls on for the id, then follow the note
above `KeyholderNotification` in `ios/project.yml`.
