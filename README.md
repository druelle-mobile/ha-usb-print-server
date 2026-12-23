# USB print server for Home Assistant

[![CI](https://github.com/druelle-mobile/ha-usb-print-server/actions/workflows/ci.yml/badge.svg)](https://github.com/druelle-mobile/ha-usb-print-server/actions/workflows/ci.yml)

**English** · [Français](#français)

A Home Assistant app that gives old USB printers a second life on the network. Plug a printer into the
machine that runs Home Assistant: it is recognised, set up, and ready for the computers and phones of
the house.

- **Nothing to configure**: the driver is chosen from what the printer reports over USB.
- **Several printers at once**, each with its own queue, kept after a restart.
- **Works with** Windows, macOS, Linux, Android and iOS, through the standard IPP protocol.
- **Locked down**: no web interface, no remote administration, local network only.

> [!NOTE]
> **Confirmed on paper so far:** Samsung ML-1674 (ML-1670 series), from Windows 11, macOS, iOS and
> Android. For the other printers, automated tests cover detection, drivers and printing up to the USB port. Reports are
> welcome, whether it works or not.

## Supported printers

| Brand | Driver |
| --- | --- |
| HP | HPLIP |
| Brother lasers | brlaser |
| Samsung lasers, and some Xerox, Dell, Lexmark and Toshiba | SpliX |
| Any brand, if the printer speaks PCL XL, PostScript or PCL 5 | generic |

**[Full list by brand and model](docs/PRINTERS.md)**

Some printers cannot work, and the log says why: HP models that need HP's proprietary plugin (LaserJet
1020, P1005…) and printers that only have a driver from their maker (Canon LBP2900…).

## Installation

You need Home Assistant OS on a 64-bit PC (`amd64`).

1. Add this repository to the app store:

   [![Add the repository to Home Assistant](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Fdruelle-mobile%2Fha-usb-print-server)

   Or by hand: **Settings > Apps > App store > ⋮ > Repositories**, then paste
   `https://github.com/druelle-mobile/ha-usb-print-server`.
2. Open **Serveur d'impression USB** in the store and choose **Install**. The image is built on your
   machine: allow several minutes.
3. In **Configuration**, set **Allowed networks** to your own network, for example `192.168.1.0/24`.
4. Turn on **Start on boot** and **Watchdog**, then start the app.
5. Plug the printer in and switch it on. The **Log** shows the address to use:

   ```
   Queue Brother-HL-2130 ready, driver "Brother HL-2130 series". Address: http://<Home Assistant IP>:631/printers/Brother-HL-2130
   ```

## Adding the printer to your devices

### Automatically: the AirPrint announcer

Install the second app of this repository, **Annonce AirPrint**, and start it. The printers then show up on
their own in the print dialogs of iPhone, iPad, Mac and Android. There is nothing to configure. Finding and
printing this way is confirmed on iOS and macOS.

On a Mac, add the printer in **System Settings > Printers & Scanners > Add Printer** and keep the choice
already made in **Use**: it is the name of the printer, such as "Samsung ML-1670, 2.0.0".

It is optional and separate on purpose: announcements need access to the network of the machine, and this
app sees neither the USB ports nor the documents (see [Security](#security)).

### By hand

Replace `YOUR_HA_IP` with the IP address of Home Assistant and `QUEUE` with the name shown in the log.

**Windows 11**: open **Terminal (Admin)** (right-click on the Start button), paste this block with your
address and the name you like, then press Enter. It takes about 20 seconds.

```powershell
& {
  $name = "My printer"
  $url = "http://YOUR_HA_IP:631/printers/QUEUE"

  $ports = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors\WSD Port\Ports"
  # Windows connects to the printer and prepares its port and driver.
  $job = Start-Job { Add-Printer -Name $using:name -IppURL $using:url -ErrorAction Stop }
  $added = $null; $ready = 0
  foreach ($second in 1..60) {
    Start-Sleep 1
    $id = Get-PnpDevice | Where-Object InstanceId -like "SWD\IPP\*" | Where-Object { $url -eq
      (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName "{656A3BB3-ECC0-43FD-8477-4AE0404A96CD} 4102").Data }
    $port = Get-ChildItem $ports -ErrorAction Ignore | Where-Object { $id -and
      $id.InstanceId -like "*\$($_.GetValue('Printer UUID'))" } | Select-Object -First 1
    if (-not $port) { if ($job.State -ne "Running") { break }; continue }
    $added = Get-Printer | Where-Object PortName -eq $port.PSChildName | Select-Object -First 1
    if ($added) { break }
    # Windows often stops there, without creating the printer: do it.
    $driver = Get-PrinterDriver "Microsoft IPP Class Driver" -ErrorAction Ignore
    if ($driver -and ++$ready -gt 5) {
      Add-Printer -Name $name -DriverName $driver.Name -PortName $port.PSChildName
      $added = Get-Printer | Where-Object PortName -eq $port.PSChildName; break
    }
  }
  if ($added) { "Ready: $($added.Name)" }
  else { Receive-Job $job -ErrorAction Continue; "Not added. Check the address, the name (not already used) and that the printer is in the log." }
  Remove-Job $job -Force
}
```

It can be pasted again safely, for example after an attempt that did not finish.

**macOS**: in the Terminal, `lpadmin -p QUEUE -E -v ipp://YOUR_HA_IP:631/printers/QUEUE -m everywhere`. The
**IP** tab of the printer settings does not always offer AirPrint, and its generic PostScript driver does not
work with this server.

**Linux**: `lpadmin -p QUEUE -E -v ipp://YOUR_HA_IP:631/printers/QUEUE -m everywhere`

**Android**: in the printing settings, **Default Print Service > Add printer > Add printer by IP
address**, then `ipp://YOUR_HA_IP:631/printers/QUEUE`.

**iPhone, iPad**: iOS has no field to type an address, so this takes a profile. Edit `YOUR_HA_IP` and `QUEUE` in [phone/printer.mobileconfig](phone/printer.mobileconfig),
send yourself the file, open it and install the profile in **Settings > General > VPN & Device
Management**. It is reported as unsigned, which is expected.

## Options

| Option | Use |
| --- | --- |
| Allowed networks | The only private networks that may print. |
| Paper size, Toner save | Default settings of the printers. |
| Forced drivers | See [Forcing a driver](#forcing-a-driver). |
| Forget missing printers | At startup, removes the printers that are not plugged in and switched on. |
| Accept raw data | Fallback, to print from Windows with the maker's own driver. |
| Verbose log | Troubleshooting only: document names may appear in the log. |

### Forcing a driver

If the log says `no driver found`, or if pages come out wrong, try the driver of a similar model or a
generic one: `Generic PCL XL`, `Generic PostScript` or `Generic PCL`.

```yaml
- printer: HL-2135        # part of the queue name
  driver: Brother HL-2130 series
```

If it works, please report it so that the printer can be recognised for everyone.

## Updating

New versions show up in Home Assistant like those of any other app. The image is rebuilt with the latest
Alpine packages, including security fixes.

**Rebuild** alone does not bring fixes: it reuses the packages that were already downloaded.

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| The app is not in the store | Reload with Ctrl+F5, then check **Settings > System > Logs > Supervisor**. |
| The installation fails | The build error is in the Supervisor log. |
| The printer does not appear in the log | Unplug it and plug it back in, try another port, wait 10 seconds. |
| A device cannot find the printer, or access is denied | Use the IP address, not `homeassistant.local`, and check **Allowed networks**. |
| A job keeps waiting | It prints when the printer is back, and is cancelled after 12 hours. Restarting the app loses it. |
| `Self-test … FAILED` in the log | The lines that follow give the reason. |
| "Permission denied" at startup | The AppArmor profile may be too strict. Please report it with the lines from the log. |

## Security

- Only `root`, inside the container, can administer CUPS. There is no web interface.
- Printing is limited to the allowed networks, 200 MB per job and 20 jobs at a time.
- Only PDF, PWG, URF, JPEG and PNG files are accepted: no PostScript, no raw data by default.
- The app has no access to Home Assistant, the Supervisor or Docker, and has its own AppArmor profile.
- The print server is isolated from the network of the machine. Only the optional AirPrint announcer has
  access to it, to say that the printers exist. It reads their list from the print server, nothing else.
- Any device of the allowed networks can print without a password. Never open port 631 to the Internet.

## Development

The CI builds the images, prints a page with a sample of the drivers, runs the app with fake USB
printers, then looks for them over the network as an iPhone does. Started by hand with `all_drivers`, it goes through every driver. The tests are in
[tests/](tests) and need Linux, Docker and AppArmor. `docs/PRINTERS.md` is generated.

Versions follow [semantic versioning](https://semver.org) and are computed from the titles of merged pull
requests: `fix:` leads to 1.2.**4**, `feat:` to 1.**3**.0 and `feat!:` to **2**.0.0. `docs:`, `ci:`, `test:`, `refactor:` and `chore:` do not lead to a new version. A release pull request
gathers the changes; merging it publishes the version, and Home Assistant offers the update. GitHub holds
the checks of pull requests opened by a workflow: start them with **Approve workflows to run**.

Every Monday, a workflow rebuilds the image with the latest Alpine packages, tries the driver packages that
are new in Alpine, and opens a pull request with what changed. Nothing is merged without a review. The driver
packages are listed in [packages.tsv](usb_print_server/drivers/packages.tsv).

## License

The files of this repository are under the [MIT license](LICENSE). The image is built on your machine from
Alpine packages (CUPS, Ghostscript, HPLIP, brlaser, Avahi and others) and from the sources of SpliX and JBIG-KIT
(GPL). They keep their own licenses.

## Français

[English](#usb-print-server-for-home-assistant) · **Français**

Une application Home Assistant qui redonne vie aux vieilles imprimantes USB, sur le réseau. Branchez une
imprimante sur la machine qui fait tourner Home Assistant : elle est reconnue, configurée et prête pour
les ordinateurs et téléphones de la maison.

- **Rien à configurer** : le pilote est choisi d'après ce que l'imprimante annonce en USB.
- **Plusieurs imprimantes à la fois**, chacune avec sa file, conservées après un redémarrage.
- **Compatible** Windows, macOS, Linux, Android et iOS, par le protocole standard IPP.
- **Verrouillée** : ni interface web, ni administration à distance, réseau local seulement.

> [!NOTE]
> **Confirmée sur papier à ce jour :** Samsung ML-1674 (série ML-1670), depuis Windows 11, macOS, iOS et
> Android. Pour les autres imprimantes, des tests automatiques couvrent la détection, les pilotes et l'impression jusqu'au
> port USB. Les retours sont bienvenus, que ça marche ou non.

### Imprimantes prises en charge

| Marque | Pilote |
| --- | --- |
| HP | HPLIP |
| Lasers Brother | brlaser |
| Lasers Samsung, et certains Xerox, Dell, Lexmark et Toshiba | SpliX |
| Toute marque, si l'imprimante parle PCL XL, PostScript ou PCL 5 | générique |

**[Liste complète par marque et modèle](docs/PRINTERS.md)** (en anglais)

Certaines imprimantes ne peuvent pas marcher, et le journal dit pourquoi : les HP qui exigent le module
propriétaire de HP (LaserJet 1020, P1005…) et celles qui n'ont que le pilote de leur fabricant (Canon
LBP2900…).

### Installation

Il faut Home Assistant OS sur un PC 64 bits (`amd64`).

1. Ajoutez ce dépôt à la boutique d'applications :

   [![Ajouter le dépôt à Home Assistant](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Fdruelle-mobile%2Fha-usb-print-server)

   Ou à la main : **Paramètres > Applications > Boutique > ⋮ > Dépôts**, puis collez
   `https://github.com/druelle-mobile/ha-usb-print-server`.
2. Ouvrez **Serveur d'impression USB** dans la boutique et choisissez **Installer**. L'image est construite
   sur votre machine : comptez plusieurs minutes.
3. Dans **Configuration**, indiquez votre réseau dans **Réseaux autorisés**, par exemple `192.168.1.0/24`.
4. Activez **Lancer au démarrage** et **Chien de garde**, puis démarrez l'application.
5. Branchez l'imprimante et allumez-la. Le **Journal** (en anglais) donne l'adresse à utiliser :

   ```
   Queue Brother-HL-2130 ready, driver "Brother HL-2130 series". Address: http://<Home Assistant IP>:631/printers/Brother-HL-2130
   ```

### Ajouter l'imprimante sur vos appareils

#### Automatiquement : l'annonce AirPrint

Installez la deuxième application de ce dépôt, **Annonce AirPrint**, et démarrez-la. Les imprimantes
apparaissent alors toutes seules dans les fenêtres d'impression des iPhone, iPad, Mac et Android. Il n'y a
rien à configurer. La détection et l'impression par ce moyen sont confirmées sur iOS et macOS.

Sur un Mac, ajoutez l'imprimante dans **Réglages Système > Imprimantes et scanners > Ajouter une imprimante**
et gardez le choix déjà fait dans **Utiliser** : c'est le nom de l'imprimante, par exemple « Samsung ML-1670,
2.0.0 ».

Elle est facultative, et séparée exprès : les annonces ont besoin d'un accès au réseau de la machine, et
cette application ne voit ni les ports USB ni les documents (voir [Sécurité](#sécurité)).

#### À la main

Remplacez `IP_DE_HA` par l'adresse IP de Home Assistant et `FILE` par le nom affiché dans le journal.

**Windows 11** : ouvrez **Terminal (administrateur)** (clic droit sur le bouton Démarrer), collez ce bloc
avec votre adresse et le nom de votre choix, puis appuyez sur Entrée. Il faut environ 20 secondes.

```powershell
& {
  $name = "Mon imprimante"
  $url = "http://IP_DE_HA:631/printers/FILE"

  $ports = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors\WSD Port\Ports"
  # Windows se connecte à l'imprimante et prépare son port et son pilote.
  $job = Start-Job { Add-Printer -Name $using:name -IppURL $using:url -ErrorAction Stop }
  $added = $null; $ready = 0
  foreach ($second in 1..60) {
    Start-Sleep 1
    $id = Get-PnpDevice | Where-Object InstanceId -like "SWD\IPP\*" | Where-Object { $url -eq
      (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName "{656A3BB3-ECC0-43FD-8477-4AE0404A96CD} 4102").Data }
    $port = Get-ChildItem $ports -ErrorAction Ignore | Where-Object { $id -and
      $id.InstanceId -like "*\$($_.GetValue('Printer UUID'))" } | Select-Object -First 1
    if (-not $port) { if ($job.State -ne "Running") { break }; continue }
    $added = Get-Printer | Where-Object PortName -eq $port.PSChildName | Select-Object -First 1
    if ($added) { break }
    # Windows s'arrête souvent là, sans créer l'imprimante : on le fait.
    $driver = Get-PrinterDriver "Microsoft IPP Class Driver" -ErrorAction Ignore
    if ($driver -and ++$ready -gt 5) {
      Add-Printer -Name $name -DriverName $driver.Name -PortName $port.PSChildName
      $added = Get-Printer | Where-Object PortName -eq $port.PSChildName; break
    }
  }
  if ($added) { "Prête : $($added.Name)" }
  else { Receive-Job $job -ErrorAction Continue; "Pas ajoutée. Vérifiez l'adresse, le nom (pas déjà pris) et que l'imprimante est dans le journal." }
  Remove-Job $job -Force
}
```

Vous pouvez le recoller sans risque, par exemple après un essai qui n'a pas abouti.

**macOS** : dans le Terminal, `lpadmin -p FILE -E -v ipp://IP_DE_HA:631/printers/FILE -m everywhere`.
L'onglet **IP** des réglages d'imprimantes ne propose pas toujours AirPrint, et son pilote PostScript
générique ne marche pas avec ce serveur.

**Linux** : `lpadmin -p FILE -E -v ipp://IP_DE_HA:631/printers/FILE -m everywhere`

**Android** : dans les réglages d'impression, **Service d'impression par défaut > Ajouter une imprimante >
Ajouter au moyen de l'adresse IP**, puis `ipp://IP_DE_HA:631/printers/FILE`.

**iPhone, iPad** : iOS ne permet pas de saisir une adresse, il faut donc un profil. Remplacez `YOUR_HA_IP` et `QUEUE` dans
[phone/printer.mobileconfig](phone/printer.mobileconfig), envoyez-vous le fichier, ouvrez-le, puis installez
le profil dans **Réglages > Général > VPN et gestion de l'appareil**. Il est signalé comme non signé, c'est
normal.

### Options

| Option | Rôle |
| --- | --- |
| Réseaux autorisés | Les seuls réseaux privés qui peuvent imprimer. |
| Format de papier, Économie de toner | Réglages par défaut des imprimantes. |
| Pilotes imposés | Voir [Imposer un pilote](#imposer-un-pilote). |
| Oublier les imprimantes absentes | Au démarrage, retire celles qui ne sont pas branchées et allumées. |
| Accepter les données brutes | Secours, pour imprimer depuis Windows avec le pilote du fabricant. |
| Journal détaillé | Dépannage seulement : des noms de documents peuvent apparaître. |

#### Imposer un pilote

Si le journal indique `no driver found`, ou si les pages sortent mal, essayez le pilote d'un modèle proche
ou un pilote générique : `Generic PCL XL`, `Generic PostScript` ou `Generic PCL`.

```yaml
- printer: HL-2135        # une partie du nom de la file
  driver: Brother HL-2130 series
```

Si ça marche, signalez-le pour que l'imprimante soit reconnue chez tout le monde.

### Mise à jour

Les nouvelles versions apparaissent dans Home Assistant comme pour toute autre application. L'image est
reconstruite avec les derniers paquets Alpine, correctifs de sécurité compris.

**Reconstruire** seul n'apporte pas de correctifs : les paquets déjà téléchargés sont réutilisés.

### Dépannage

| Symptôme | À faire |
| --- | --- |
| L'application n'est pas dans la boutique | Rechargez avec Ctrl+F5, puis regardez **Paramètres > Système > Journaux > Supervisor**. |
| L'installation échoue | L'erreur de construction est dans le journal du Supervisor. |
| L'imprimante n'apparaît pas dans le journal | Débranchez-la et rebranchez-la, essayez un autre port, attendez 10 secondes. |
| Un appareil ne trouve pas l'imprimante, ou l'accès est refusé | Utilisez l'adresse IP, pas `homeassistant.local`, et vérifiez **Réseaux autorisés**. |
| Un travail reste en attente | Il part quand l'imprimante revient et il est annulé après 12 heures. Redémarrer l'application le perd. |
| `Self-test … FAILED` dans le journal | Les lignes suivantes donnent la raison. |
| « Permission denied » au démarrage | Le profil AppArmor est peut-être trop strict. Signalez-le avec les lignes du journal. |

### Sécurité

- Seul `root`, dans le conteneur, peut administrer CUPS. Il n'y a pas d'interface web.
- L'impression est limitée aux réseaux autorisés, à 200 Mo par travail et à 20 travaux à la fois.
- Seuls les fichiers PDF, PWG, URF, JPEG et PNG sont acceptés : ni PostScript, ni données brutes par défaut.
- L'application n'a aucun accès à Home Assistant, au Supervisor ou à Docker, et a son propre profil AppArmor.
- Le serveur d'impression est isolé du réseau de la machine. Seule l'annonce AirPrint, facultative, y a
  accès, pour signaler que les imprimantes existent. Elle lit leur liste sur le serveur, rien d'autre.
- Tout appareil des réseaux autorisés peut imprimer sans mot de passe. N'ouvrez jamais le port 631 sur Internet.

### Licence

Les fichiers de ce dépôt sont sous [licence MIT](LICENSE). L'image est construite sur votre machine à partir
de paquets Alpine (CUPS, Ghostscript, HPLIP, brlaser, Avahi et d'autres) et des sources de SpliX et de JBIG-KIT
(GPL). Ils gardent leur propre licence.
