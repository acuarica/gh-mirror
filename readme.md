## Gitea/Termux

Setup Gitea https://about.gitea.com/ instance to mirror GitHub repositories.

Get Termux https://github.com/termux/termux-app/releases.

### SSH Setup

```sh
sv-enable sshd
```

### Gitea Setup

Install Gitea

```
pkg install gitea
```

Start Gitea as a service https://wiki.termux.com/wiki/Termux-services

```sh
#!/data/data/com.termux/files/usr/bin/sh

export SSL_CERT_FILE=$PREFIX/etc/tls/cacert.pem

exec gitea web 2>&1
```

```sh
mkdir -p $PREFIX/var/service/gitea/log
ln -sf $PREFIX/share/termux-services/svlogger $PREFIX/var/service/gitea/log/run
```

```sh
cat $PREFIX/var/log/sv/gitea/current
```

```sh
cat $PREFIX/bin/log/gitea.log
```
### Certificates
https://curl.se/docs/sslcerts.html

```json
{"message":"Get https://api.github.com/repos/acuarica/work: x509: certificate signed by unknown authority","url":"http://localhost:3000/api/swagger"}
```

```sh
curl --output $PREFIX/etc/tls/cacert.pem https://curl.se/ca/cacert.pem
```

### Increase pagination max limit
Append the following to `$PREFIX/bin/custom/conf/app.ini`

```toml
# Increase pagination max limit
# https://docs.gitea.com/administration/config-cheat-sheet/#api-api
[api]
MAX_RESPONSE_ITEMS = 100
```

$ sv restart gitea
