# Zeigt, welches X-Real-IP bei Auth ankommt, also nach welchem Schlüssel Auth seine Rate Limits
# zählt (hosting/README.md, „Adressen“). Läuft auf dem Server mit python3 aus Debian im Netz-
# Namespace des Containers auth und liest dessen eingehende Anfragen auf Port 9999 mit.
#
# Gibt nie Adressen aus: je Anfrage nur Methode, erster Pfadteil, Quelle (Web-App, Test mit dem
# angegebenen User-Agent, andere), Art der Adresse (Docker-Netz, öffentlich IPv4/IPv6, fehlt) und
# einen Hash mit dem Salz von stdin. Gleiche Zeilen erscheinen nur einmal.
#
#   salz=$(openssl rand -hex 16)
#   echo "$salz" | ssh stadtsammeln 'nsenter -t "$(docker inspect -f "{{.State.Pid}}" stadtsammeln-auth-1)" \
#     -n python3 /opt/stadtsammeln/hosting/mitschnitt-x-real-ip.py 30 rltest'
#   # währenddessen: curl -A rltest 'https://api.stadtsammeln.timothy.de/auth/v1/verify?type=magiclink&token=x'
import hashlib, hmac, ipaddress, socket, sys, time

dauer, tag = float(sys.argv[1]), sys.argv[2]
salz = sys.stdin.readline().strip().encode()
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.ntohs(3))
s.bind(("eth0", 0))
s.settimeout(1)
ende = time.time() + dauer
gesehen = set()


def art(wert):
    if not wert:
        return "fehlt"
    try:
        ip = ipaddress.ip_address(wert)
    except ValueError:
        return "kein-IP:" + ("web" if wert == "web" else "?")
    if ip in ipaddress.ip_network("172.16.0.0/12"):
        return "Docker-Netz"
    if ip.is_private or ip.is_loopback:
        return "privat"
    return "öffentlich-IPv%d" % ip.version


while time.time() < ende:
    try:
        rahmen = s.recv(65535)
    except socket.timeout:
        continue
    if rahmen[12:14] != b"\x08\x00":
        continue
    ip = rahmen[14:]
    ihl = (ip[0] & 15) * 4
    if ip[9] != 6:
        continue
    tcp = ip[ihl:]
    if int.from_bytes(tcp[2:4], "big") != 9999:
        continue
    daten = tcp[(tcp[12] >> 4) * 4:]
    if not daten[:8].split(b" ")[0] in (b"GET", b"POST", b"PUT", b"DELETE", b"PATCH"):
        continue
    kopf = daten.split(b"\r\n\r\n", 1)[0].decode("latin-1").split("\r\n")
    methode, pfad = kopf[0].split(" ")[:2]
    felder = {}
    for z in kopf[1:]:
        if ":" in z:
            k, v = z.split(":", 1)
            felder[k.strip().lower()] = v.strip()
    wert = felder.get("x-real-ip", "").split(",")[0].strip()
    quelle = "web-app" if "supabase-ssr" in felder.get("x-client-info", "") else (
        "test:" + tag if tag in felder.get("user-agent", "") else "andere")
    h = hmac.new(salz, wert.encode(), hashlib.sha256).hexdigest()[:10] if wert else "-"
    zeile = (methode, "/" + pfad.split("?")[0].strip("/").split("/")[0], quelle, art(wert), h)
    if zeile not in gesehen:
        gesehen.add(zeile)
        print(*zeile, flush=True)
