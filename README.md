# DayClose+ (Flutter)

Same app as DayClose, built like Restockk: a real Windows program + Android APK.
Uses the same Supabase database, logins and bill reader as DayClose.

## Build (on the laptop)
1. Put this folder at `D:\Dayclose\dayclose-plus`.
2. Double-click **Build DayClose+.bat**. It makes the Windows app and the phone APK in `release\`,
   and puts a **DayClose+** shortcut on the desktop.
3. First time on phones: send `release\DayClosePlus_phone_vN.apk` (WhatsApp / USB) and install it.
4. Later updates: DayClose+ → Settings → Options → **Publish app update** → choose the 2 new files.
   Every phone and PC then offers "Update now".

Database: `database/09_app_updates.sql` (already run).
