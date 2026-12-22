# USB print server

Shares USB printers on the home network. Plug a printer in and switch it on: the log then gives its
driver and its address, `http://IP_ADDRESS:631/printers/QUEUE`.

- **Allowed networks**: only these private networks may print.
- **Paper size**, **Toner save**: default settings of the printers.
- **Forced drivers**: only if a printer is not recognised or prints badly.
- **Forget missing printers**: at startup, removes the printers that are not plugged in.
- **Accept raw data**: fallback, to use the manufacturer's driver on Windows.
- **Verbose log**: for troubleshooting only.

Turn on **Watchdog** so that Home Assistant restarts the app if it stops.

To get security fixes, change `version` in `config.yaml`, then update the app.
"Rebuild" without changing the version reuses the old packages.

## Français

Partage les imprimantes USB sur le réseau de la maison. Branche et allume une imprimante : le journal
donne ensuite son pilote et son adresse, `http://ADRESSE_IP:631/printers/FILE`.

- **Réseaux autorisés** : seuls ces réseaux privés peuvent imprimer.
- **Format de papier**, **Économie de toner** : réglages par défaut des imprimantes.
- **Pilotes imposés** : seulement si une imprimante n'est pas reconnue ou imprime mal.
- **Oublier les imprimantes absentes** : au démarrage, retire celles qui ne sont pas branchées.
- **Accepter les données brutes** : secours, pour utiliser le pilote du fabricant sous Windows.
- **Journal détaillé** : pour un dépannage seulement.

Active le **Chien de garde** pour que Home Assistant relance l'application si elle s'arrête.

Pour récupérer les correctifs de sécurité, change `version` dans `config.yaml`, puis mets à jour
l'application. « Reconstruire » sans changer la version réutilise les anciens paquets.
