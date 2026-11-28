# mirror

Mirror GitHub repositories into a Gitea instance running on Termux.
Setup Gitea https://about.gitea.com/ instance to mirror GitHub repositories.


## Install Termux

Get the Termux APK corresponding to your device from https://github.com/termux/termux-app/releases.

> [!TIP]
> Ensure you install a debug release,
> so you can execute `run-as` to install `openssh` and setup `authorized_keys` (see below).

```console
$ adb install termux-app_v0.119.0-beta.3+apt-android-7-github-debug_arm64-v8a.apk
Performing Streamed Install
Success
```

Start Termux from the device itself.
In addition to start a Termux session,
this will also finishing up installing bootstrap packages.


## Install and Setup OpenSSH access

Visit https://wiki.termux.com/wiki/Remote_Access#SSH to find more information about SSH on Termux.
Start a new Termux shell from ADB and run the following commands

```console
$ adb shell run-as com.termux
> source /data/data/com.termux/files/usr/etc/termux/termux.env
> pkg update
> pkg install openssh
```

> [!NOTE]
> The `> ` shown above is just to indicate that you need to input the mentioned command.
> The shell running by default is `/bin/sh`, which does not display any prompt.

**Setup `authorized_keys`.**

Instead of using `passwd` to set up temporary password,
we can edit the `authorized_keys` directly.

Get your SSH public key, for example `~/.ssh/id_ed25519.pub`.
Append your public key to `authorized_keys` and start `sshd`.

```sh
> echo "<your ssh key.pub>" >> /data/data/com.termux/files/home/.ssh/authorized_keys
> sshd
```

Now you can access your device through SSH.

### Setup `sshd` as a service

You can also enable `sshd` to autostart when Termux starts.
Run the following

```sh
pkg install termux-services
sv-enable sshd
```

This uses https://wiki.termux.com/wiki/Termux-services to manage services in Termux.

### Include SSH host for easy access

Once you have the IP of the device running on your network,
you can setup a host in `~/.ssh/config` to avoid repeting the connection IP and port.
For example

```
Host a50
  HostName 192.168.1.154
  User u0_a256
  Port 8022
```

Adjust the parameters according to your preferences and configuration.


## Install and Setup Gitea

### Install Gitea

```
pkg install gitea
```

### Start Gitea as a service

This uses https://wiki.termux.com/wiki/Termux-services to manage services.

Create the directory for the Gitea service and its logger.

```sh
mkdir -p $PREFIX/var/service/gitea/log
```

Create the start up script and set it as executable.

```sh
cat << EOF > $PREFIX/var/service/gitea/run
#!/data/data/com.termux/files/usr/bin/sh

exec gitea web 2>&1
EOF
```

```sh
chmod +x $PREFIX/var/service/gitea/run
```

And create its logger.

```sh
ln -sf $PREFIX/share/termux-services/svlogger $PREFIX/var/service/gitea/log/run
```

Start Gitea as service.

```sh
sv start gitea
```

Visit `http://<device-ip>:3000` and follow the instructions to setup your Gitea instance.

### Logs

Logs from standard output of the Gitea process

```sh
cat $PREFIX/var/log/sv/gitea/current
```

Gitea logs

```sh
cat $PREFIX/bin/log/gitea.log
```

### Use HTTPS

Generate both a private key and the certificate.

```sh
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout key.pem -out cert.pem -sha256 -days 365 -nodes \
    -subj "/CN=<IP>" \
    -addext "subjectAltName=IP:<IP>"
```

View details of your certificate.

```sh
openssl x509 -noout -text -in cert.pem
```

Follow https://docs.gitea.com/administration/https-setup/#using-the-built-in-server to configure Gitea to use `https` with a self-signed certificate.

Include `cert.pem` as a trusted certificate so browsers can display it as secure.

### Outdated Certificates

On older versions of Gitea/Android/Termux there is an issue with certificates when importing GitHub repos.

```json
{"message":"Get https://api.github.com/repos/acuarica/work: x509: certificate signed by unknown authority","url":"http://localhost:3000/api/swagger"}
```

Update your certificates

```sh
curl --output $PREFIX/etc/tls/cacert.pem https://curl.se/ca/cacert.pem
```

and add the following line before `exec` in `$PREFIX/var/service/gitea/run`

```sh
export SSL_CERT_FILE=/data/data/com.termux/files/usr/etc/tls/cacert.pem
```

More information on certificates can be found here https://curl.se/docs/sslcerts.html.

### Increase pagination max limit

Append the following to `$PREFIX/bin/custom/conf/app.ini`

```toml
# Increase pagination max limit
# https://docs.gitea.com/administration/config-cheat-sheet/#api-api
[api]
MAX_RESPONSE_ITEMS = 100
```

Restart the Gitea instance so your changes take effect.

```sh
sv restart gitea
```


## Mirror GitHub Repositories

### Create an Access Token on Gitea

Ensure it has sufficient permissions to create repositories.

- **repository** Read and Write
- **user** Read

