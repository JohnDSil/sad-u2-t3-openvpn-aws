#!/usr/bin/env bash
# Configura IP Forwarding, NAT MASQUERADE y reglas nftables para tun0 en Debian 13 (AWS EC2)
set -euo pipefail

EXT_IF="${EXT_IF:-ens5}"
VPN_NET="${VPN_NET:-10.8.0.0/24}"

echo "[*] Activando IPv4 forwarding..."
sudo install -m 644 "$(dirname "$0")/99-openvpn.conf" /etc/sysctl.d/99-openvpn.conf
sudo sysctl -p /etc/sysctl.d/99-openvpn.conf >/dev/null

echo "[*] Aplicando reglas NAT y FORWARD para ${VPN_NET} -> ${EXT_IF}..."
sudo iptables -C FORWARD -i tun0 -j ACCEPT 2>/dev/null ||     sudo iptables -A FORWARD -i tun0 -j ACCEPT
sudo iptables -C FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null ||     sudo iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -t nat -C POSTROUTING -s "${VPN_NET}" -o "${EXT_IF}" -j MASQUERADE 2>/dev/null ||     sudo iptables -t nat -A POSTROUTING -s "${VPN_NET}" -o "${EXT_IF}" -j MASQUERADE

if command -v nft >/dev/null 2>&1 && sudo nft list table inet filter >/dev/null 2>&1; then
    echo "[*] Añadiendo excepciones para tun0 en nftables (Debian 13)..."
    sudo nft add rule inet filter input iifname "tun0" accept
    sudo nft add rule inet filter forward iifname "tun0" accept
    sudo nft add rule inet filter forward ct state established,related accept
fi

echo "[+] Configuración de enrutamiento y NAT completada."
