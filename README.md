# U2-T3 · Despliegue de Servidor OpenVPN en AWS EC2 (Debian 13 Trixie)

> **Módulo:** Seguridad y Alta Disponibilidad (SAD) — 2.º ASIR  
> **Estación Cliente:** `2asird@PC213` (VirtualBox · Debian 12 · OpenVPN 2.6)  
> **Servidor Real:** AWS EC2 Debian 13 (Trixie) · `13.220.82.34` (`us-east-1`, Ashburn, Virginia, US)  
> **Documento PDF completo:** [U2_T3_OpenVPN_AWS_2asird_PC213.pdf](U2_T3_OpenVPN_AWS_2asird_PC213.pdf)

---

## 1. Arquitectura Desplegada

En esta guía paso a paso se documenta el despliegue real de un servidor **OpenVPN 2.6.14** sobre una instancia **AWS EC2 con Debian 13 (Trixie)**, utilizando una PKI completa con **Easy-RSA 3.2.2**, cifrado autenticado **TLSv1.3 + `tls-crypt` + `AES-256-GCM`**, enrutamiento IPv4 + NAT `MASQUERADE` en la interfaz pública `ens5` y reglas `nftables` en Debian 13.

![Arquitectura OpenVPN en AWS EC2](diagramas/diag_aws_openvpn.svg)

| Componente | Identificador / Interfaz | Direccionamiento IP | Función |
| :--- | :--- | :--- | :--- |
| **Cliente Local (VM)** | `2asird@PC213` (`eth0` / `tun0`) | LAN `10.0.2.15` · VPN `10.8.0.2/24` | Establece el túnel TLS con `cliente_pc213.ovpn` y redirige todo su tráfico por `tun0`. |
| **Servidor AWS EC2** | `ip-172-31-31-205` (`ens5` / `tun0`) | VPC `172.31.31.205/20` · EIP `13.220.82.34` · VPN `10.8.0.1/24` | Termina el túnel en `172.31.31.205:443/TCP`, aplica IP Forwarding y NAT `MASQUERADE` en `ens5`. |
| **PKI / CA** | Easy-RSA 3.2.2 (`OpenVPN-ASIR-CA`) | `/etc/openvpn/server/easy-rsa/pki/` | Emisión y firma de certificados X.509 de servidor/clientes, `dh.pem` y clave simétrica `ta.key`. |

---

## 2. Paso 1 y 2: Security Group en AWS, Acceso SSH e Instalación

### Reglas del Security Group (EC2)

| Tipo | Protocolo | Puerto | Origen | Motivo |
| :--- | :---: | :---: | :--- | :--- |
| SSH | TCP | `22` | IP admin | Administración remota con `laclave.pem`. |
| OpenVPN (estándar) | UDP | `1194` | `0.0.0.0/0` | Puerto por defecto de OpenVPN. |
| HTTPS / OpenVPN TCP | TCP | `443` | `0.0.0.0/0` | Alternativa empleada cuando la red del aula filtra UDP/1194. |
| HTTP (Certbot) | TCP | `80` | `0.0.0.0/0` | Validación ACME `HTTP-01` para Let's Encrypt. |

### Conexión SSH e instalación en Debian 13 (Trixie)

```bash
ssh -i ~/.ssh/laclave.pem admin@13.220.82.34
sudo apt update && sudo apt upgrade -y
sudo apt install -y openvpn easy-rsa iptables-persistent
```

![Paso 1 y 2: SSH a AWS EC2 Debian 13 y Paquetes](capturas/cap01_aws_ssh_paquetes.png)

---

## 3. Paso 3 y 4: PKI con Easy-RSA 3, Certificados y `tls-crypt`

Se inicializa la Autoridad Certificadora propia (`CN=OpenVPN-ASIR-CA`), se generan los parámetros Diffie-Hellman (`dh.pem`), el certificado del servidor y la clave simétrica `ta.key` (`tls-crypt`) que protege el canal de control frente a escaneos y ataques DoS:

```bash
sudo mkdir -p /etc/openvpn/server/easy-rsa
sudo cp -r /usr/share/easy-rsa/* /etc/openvpn/server/easy-rsa/
cd /etc/openvpn/server/easy-rsa

sudo EASYRSA_BATCH=1 ./easyrsa init-pki
sudo EASYRSA_BATCH=1 EASYRSA_REQ_CN="OpenVPN-ASIR-CA" ./easyrsa build-ca nopass
sudo EASYRSA_BATCH=1 ./easyrsa gen-dh
sudo EASYRSA_BATCH=1 ./easyrsa gen-req server nopass
sudo EASYRSA_BATCH=1 ./easyrsa sign-req server server
sudo openvpn --genkey secret /etc/openvpn/server/ta.key

sudo cp pki/ca.crt pki/dh.pem pki/issued/server.crt pki/private/server.key /etc/openvpn/server/
sudo chmod 600 /etc/openvpn/server/server.key /etc/openvpn/server/ta.key
```

![Paso 3: PKI Easy-RSA, Certificados y tls-crypt](capturas/cap02_pki_easyrsa.png)

> **Nota sobre Let's Encrypt (Paso 4):** Si la instancia EC2 tiene un dominio FQDN público, se puede emitir el certificado del servidor con `sudo certbot certonly --standalone -d vpn.midominio.com` y automatizar su renovación mediante `cron`:
> ```cron
> 0 3 * * * /usr/bin/certbot renew --quiet --deploy-hook "systemctl reload openvpn-server@server"
> ```

---

## 4. Paso 5 y 7: Configuración de `server.conf` y Servicio `systemd`

Contenido activo de `/etc/openvpn/server/server.conf`:

```ini
local 172.31.31.205
port 443
proto tcp
dev tun
topology subnet
server 10.8.0.0 255.255.255.0

ca /etc/openvpn/server/ca.crt
cert /etc/openvpn/server/server.crt
key /etc/openvpn/server/server.key
dh /etc/openvpn/server/dh.pem
tls-crypt /etc/openvpn/server/ta.key

push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 8.8.8.8"
push "dhcp-option DNS 1.1.1.1"

data-ciphers AES-256-GCM:AES-128-GCM:AES-256-CBC
auth SHA256
keepalive 10 120
user nobody
group nogroup
persist-key
persist-tun
status /var/log/openvpn/openvpn-status.log 5
log-append /var/log/openvpn/openvpn.log
verb 3
```

Activación y comprobación del servicio:

```bash
sudo systemctl enable --now openvpn-server@server
sudo systemctl status openvpn-server@server --no-pager
sudo ss -tlnp | grep openvpn
```

![Paso 5 y 7: server.conf y Servicio OpenVPN](capturas/cap03_server_conf.png)

---

## 5. Paso 6: IP Forwarding, NAT `MASQUERADE` y Resolución de `nftables` en Debian 13

```bash
# Activar IP Forwarding
echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/99-openvpn.conf
sudo sysctl -p /etc/sysctl.d/99-openvpn.conf

# Reglas iptables (interfaz pública real en EC2: ens5)
sudo iptables -A FORWARD -i tun0 -j ACCEPT
sudo iptables -A FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
sudo iptables -t nat -A POSTROUTING -s 10.8.0.0/24 -o ens5 -j MASQUERADE
sudo netfilter-persistent save
```

> **Incidencia real resuelta en Debian 13 (Trixie):** La instancia contaba con una tabla `nftables` (`table inet filter`) con política `drop` en `input` y `forward` que descartaba los paquetes procedentes de `tun0`. Se permitió el tráfico de la interfaz del túnel con:
> ```bash
> sudo nft add rule inet filter input iifname "tun0" accept
> sudo nft add rule inet filter forward iifname "tun0" accept
> sudo nft add rule inet filter forward ct state established,related accept
> ```

![Paso 6: IP Forwarding, iptables NAT y nftables](capturas/cap04_iptables_nat_nft.png)

---

## 6. Paso 8 y 9: Script `gen_client.sh` y Transferencia Segura por `scp`

El script `/etc/openvpn/server/gen_client.sh` automatiza la emisión del certificado de cliente y empaqueta un perfil `.ovpn` autocontenido (`<ca>`, `<cert>`, `<key>`, `<tls-crypt>`):

```bash
sudo /etc/openvpn/server/gen_client.sh cliente_pc213
# Desde 2asird@PC213:
scp -i ~/.ssh/laclave.pem admin@13.220.82.34:~/cliente_pc213.ovpn ~/
chmod 600 ~/cliente_pc213.ovpn
```

![Paso 8 y 9: gen_client.sh y Transferencia SCP](capturas/cap05_gen_client_scp.png)

---

## 7. Paso 10: Conexión del Cliente, Verificación de IP AWS y Logs

### Conexión en `2asird@PC213`, interfaz `tun0` y rutas `def1`

```bash
sudo openvpn --config ~/cliente_pc213.ovpn
ip -4 addr show tun0
ip route show
```

![Paso 10: Conexión OpenVPN, tun0 y Rutas](capturas/cap06_cliente_conexion_rutas.png)

### Pruebas de conectividad (`ping`, `dig`, `curl ifconfig.me` e `ipinfo.io`)

| Estado | IP Pública Visible | Ubicación / Proveedor | Interfaz |
| :--- | :---: | :--- | :--- |
| **Sin VPN** | `80.31.44.195` | España (ISP local) | `eth0` (`10.0.2.15`) |
| **Con OpenVPN AWS** | **`13.220.82.34`** | **Ashburn, Virginia, US · `AS14618 Amazon.com, Inc.`** | `tun0` (`10.8.0.2`) → AWS `ens5` |

![Paso 10: Verificación IP Pública AWS y Túnel](capturas/cap07_verificacion_ip_aws.png)

### Verificación gráfica en Mozilla Firefox ESR (`https://ipinfo.io/json`)

![Verificación en Firefox ESR](capturas/cap08_firefox_aws_ip.png)

### Monitorización en el servidor AWS (`openvpn-status.log` y `openvpn.log`)

![Monitorización en AWS: openvpn-status.log y Log](capturas/cap09_logs_servidor_aws.png)

---

## 8. Anexo Técnico Rápido

- **Revocación de clientes (CRL):**
  ```bash
  cd /etc/openvpn/server/easy-rsa
  sudo ./easyrsa revoke cliente_pc213
  sudo ./easyrsa gen-crl
  sudo cp pki/crl.pem /etc/openvpn/server/crl.pem
  # Añadir "crl-verify /etc/openvpn/server/crl.pem" en server.conf y reiniciar servicio
  ```
- **Adaptación móvil (Android / iOS — OpenVPN Connect):** el perfil unificado `.ovpn` con bloques `<ca>`, `<cert>`, `<key>` y `<tls-crypt>` se importa directamente sin archivos externos; basta con omitir `user nobody` / `group nogroup` y mantener `persist-key`, `persist-tun` y `resolv-retry infinite`.
- **`dev tun` vs `dev tap`:** `tun` opera en Capa 3 (IP, mínimo overhead, compatible con Android/iOS, recomendado en el 95% de casos); `tap` opera en Capa 2 (Ethernet, propaga broadcast/ARP, solo necesario para protocolos no-IP).
- **Nota de seguridad:** Por higiene criptográfica, los archivos `cliente_pc213.ovpn`, `laclave.pem` y las claves privadas están excluidos de este repositorio mediante `.gitignore`.


---

## Archivos de configuración reproducibles (`configs/`)

Las plantillas de configuración y scripts del despliegue (con IPs y claves anonimizadas) están disponibles en [`configs/`](configs/):

- [`configs/server.conf`](configs/server.conf) — Configuración endurecida del servidor OpenVPN (`TCP/443`, `tls-crypt`, `AES-256-GCM`, `SHA256`).
- [`configs/client.ovpn.example`](configs/client.ovpn.example) — Perfil unificado de cliente con bloques PEM inline.
- [`configs/99-openvpn.conf`](configs/99-openvpn.conf) — Parámetro `sysctl` para persistir `net.ipv4.ip_forward = 1`.
- [`configs/setup-nat-nftables.sh`](configs/setup-nat-nftables.sh) — Script idempotente para configurar NAT `MASQUERADE` y la excepción `tun0` en `nftables` sobre Debian 13.
