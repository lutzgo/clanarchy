# TOTP: seed in KeePassXC first, then the YubiKeys

**Rule:** every TOTP seed lives in KeePassXC. The YubiKeys are copies of it,
made by a script. A seed that exists only on a YubiKey is lost along with
that key.

You can't read a seed back off a YubiKey. So for an account whose seed is
only on the key, you set up 2FA at the site again, once.

---

## Which accounts?

Both keys plugged in, or just yours:

```
bash /home/lgo/Projects/clanarchy/scripts/yubikey-oath-sync.sh
```

Every `? only on this key, not in KeePassXC: …` line is one account to do.
Start with the ones that matter most: email, password manager sync, bank,
GitHub, the domain registrar or Cloudflare.

---

## Per account, 5 steps

1. **At the site:** go to security settings → two-factor / authenticator app →
   *Set up again*, *Change* or *Add authenticator app*. Do not switch 2FA off
   if the site offers to add a second app instead.
2. **Get the seed:** under the QR code, click *Can't scan?* / *Enter key
   manually* / *Show secret*. Copy the text, a string like
   `JBSW Y3DP EHPK 3PXP`.
3. **In KeePassXC:** open the account's entry, or create one with **Title**
   = the site and **Username** = your login there. Then
   *Entries → TOTP → Set up TOTP…*, paste the key and keep the default
   (30 s, 6 digits) unless the site says otherwise. *OK*, then save the
   database (`Ctrl+S`).
4. **Confirm at the site:** *Entries → TOTP → Copy TOTP* (`Ctrl+T`) and paste
   the code into the site's "enter the code" box. The site now uses the new
   seed. Save any **recovery codes** it shows into the entry's *Notes*.
5. **Remove the old one from the key.** It is invalid now. Open Yubico
   Authenticator, long-press or right-click the account → *Delete*. Or:
   `ykman oath accounts delete GitHub` (part of the name is enough; it asks
   before deleting).

Once all your accounts are done, copy them onto the keys:

```
APPLY=1 bash /home/lgo/Projects/clanarchy/scripts/yubikey-oath-sync.sh
```

With both keys plugged in, both get every account. If only your own
accounts should go on her key, add `ONLY='GitHub|PayPal'` before `bash`. It
is a regular expression that matches account names.

---

## No "enter key manually" link, only a QR code

Take a screenshot of the QR code, then decode it. Here it is assumed to be
saved as `/home/lgo/qr.png`:

```
nix shell nixpkgs#zbar -c zbarimg -q --raw /home/lgo/qr.png
rm /home/lgo/qr.png
```

The output is a line like `otpauth://totp/Site:you?secret=JBSWY3DPEHPK3PXP&issuer=Site`.
The key for step 3 is the part after `secret=` and before the next `&`. If
the line also has `digits=8` or `period=60`, set those in KeePassXC's
*Custom settings*. Delete the screenshot: it *is* the seed.

---

## New accounts from now on

Skip the YubiKey app when you set up an account. Do steps 2–4 only, then run
the `APPLY=1` line above. Then the seed is never only on a key.
