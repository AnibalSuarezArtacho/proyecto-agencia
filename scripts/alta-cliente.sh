#!/bin/bash
# alta-cliente.sh <nombre>
# Da de alta a un cliente: cuenta LDAP, carpeta web, registro DNS y sitio de Apache.
# Se ejecuta como root: entra en LDAP por el socket local, sin contraseña de administrador.

set -uo pipefail

DOMINIO="agenciasuarez.lan"
BASE="dc=agenciasuarez,dc=lan"
OU_CLIENTES="ou=clientes,$BASE"
RAIZ="/srv/hosting"
GID_CLIENTES=5000
UID_INICIAL=10000
ZONA="/etc/bind/db.agenciasuarez.lan"
DIR_REPO="$(cd "$(dirname "$0")/.." && pwd)"
PLANTILLA_LDAP="$DIR_REPO/ldap/cliente-plantilla.ldif"
PLANTILLA_WEB="$DIR_REPO/apache/cliente-plantilla.conf"
RESERVADOS="srv ns1 ftp www admin root cliente"

NOMBRE=""
COPIA_ZONA=""
HECHO_LDAP=0; HECHO_CARPETA=0; HECHO_DNS=0; HECHO_WEB=0

error() { echo "ERROR: $*" >&2; }

# Deshace, en orden inverso, lo que ya se había hecho.
deshacer() {
    echo "Deshaciendo los cambios..." >&2
    if [ "$HECHO_WEB" -eq 1 ]; then
        a2dissite "$NOMBRE.conf" >/dev/null 2>&1
        rm -f "/etc/apache2/sites-available/$NOMBRE.conf"
        systemctl reload apache2 >/dev/null 2>&1
        rm -f /var/log/apache2/"$NOMBRE"-*.log
    fi
    if [ "$HECHO_DNS" -eq 1 ] && [ -s "$COPIA_ZONA" ]; then
        cp "$COPIA_ZONA" "$ZONA"
        rndc reload >/dev/null 2>&1
    fi
    if [ "$HECHO_CARPETA" -eq 1 ]; then
        rm -rf "${RAIZ:?}/$NOMBRE"
    fi
    if [ "$HECHO_LDAP" -eq 1 ]; then
        ldapdelete -Q -Y EXTERNAL -H ldapi:/// "uid=$NOMBRE,$OU_CLIENTES" >/dev/null 2>&1
    fi
    [ -n "$COPIA_ZONA" ] && rm -f "$COPIA_ZONA"
    return 0
}

fallar() { error "$*"; deshacer; exit 1; }
trap 'fallar "Interrumpido."' INT TERM

# --- Validaciones (no se toca nada hasta que todas pasan) ---
[ "$EUID" -eq 0 ] || { error "Ejecuta el script con sudo."; exit 1; }
[ $# -eq 1 ] || { echo "Uso: $0 <nombre>" >&2; exit 1; }
NOMBRE="$1"

if ! [[ "$NOMBRE" =~ ^[a-z][a-z0-9-]{2,19}$ ]] || [[ "$NOMBRE" == *- ]]; then
    error "Nombre no válido: 3 a 20 caracteres, solo minúsculas, números y guiones; empieza por letra y no acaba en guion."
    exit 1
fi
for r in $RESERVADOS; do
    [ "$NOMBRE" = "$r" ] && { error "El nombre '$NOMBRE' está reservado."; exit 1; }
done
for f in "$PLANTILLA_LDAP" "$PLANTILLA_WEB" "$ZONA"; do
    [ -f "$f" ] || { error "Falta el fichero $f"; exit 1; }
done
ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$BASE" -s base dn >/dev/null 2>&1 \
    || { error "No se puede consultar LDAP (¿está arrancado slapd?)."; exit 1; }

EXISTE=""
ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$OU_CLIENTES" -s one "(uid=$NOMBRE)" dn 2>/dev/null | grep -q '^dn:' && EXISTE="$EXISTE LDAP"
grep -qiE "^$NOMBRE[[:space:]]" "$ZONA" && EXISTE="$EXISTE DNS"
[ -e "$RAIZ/$NOMBRE" ] && EXISTE="$EXISTE carpeta"
[ -e "/etc/apache2/sites-available/$NOMBRE.conf" ] && EXISTE="$EXISTE apache"
if [ -n "$EXISTE" ]; then
    error "El cliente '$NOMBRE' ya existe (${EXISTE# })."
    exit 1
fi

# --- Datos del cliente: siguiente UID libre y contraseña aleatoria ---
ULTIMO=$(ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$OU_CLIENTES" -s one "(objectClass=posixAccount)" uidNumber 2>/dev/null | awk '/^uidNumber:/ {print $2}' | sort -n | tail -1)
if [ -z "$ULTIMO" ]; then UIDNUM=$UID_INICIAL; else UIDNUM=$((ULTIMO + 1)); fi
[ "$UIDNUM" -lt "$UID_INICIAL" ] && UIDNUM=$UID_INICIAL

PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | cut -c1-16)
[ "${#PASS}" -ge 12 ] || fallar "No se pudo generar la contraseña."
HASH=$(slappasswd -s "$PASS")

# --- 1. Cuenta LDAP ---
sed -e "s/NOMBRE/$NOMBRE/g" -e "s/UIDNUM/$UIDNUM/" -e "s|HASH|$HASH|" "$PLANTILLA_LDAP" \
    | ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null \
    || fallar "No se pudo crear la cuenta LDAP."
HECHO_LDAP=1

# --- 2. Carpeta web con página inicial ---
mkdir -p "$RAIZ/$NOMBRE/public_html" || fallar "No se pudo crear la carpeta."
HECHO_CARPETA=1
cat > "$RAIZ/$NOMBRE/public_html/index.html" <<HTML
<!DOCTYPE html>
<html lang="es">
<head><meta charset="utf-8"><title>$NOMBRE.$DOMINIO</title></head>
<body><h1>Bienvenido a $NOMBRE.$DOMINIO</h1><p>Tu web está funcionando. Sube tu contenido por FTPS.</p></body>
</html>
HTML
chown -R "$UIDNUM:$GID_CLIENTES" "$RAIZ/$NOMBRE" || fallar "No se pudieron asignar los permisos."
chmod 755 "$RAIZ/$NOMBRE" "$RAIZ/$NOMBRE/public_html"
chmod 644 "$RAIZ/$NOMBRE/public_html/index.html"

# --- 3. Registro DNS: copia de seguridad, nuevo serial, validar y recargar ---
COPIA_ZONA=$(mktemp)
cp "$ZONA" "$COPIA_ZONA"
SERIAL=$(awk '/; serial/ {print $1; exit}' "$ZONA")
[ -n "$SERIAL" ] || fallar "No se encontró el serial de la zona."
HOY=$(date +%Y%m%d)
if [ "${SERIAL:0:8}" = "$HOY" ]; then NUEVO=$((SERIAL + 1)); else NUEVO="${HOY}01"; fi
HECHO_DNS=1
sed -i "s/^\([[:space:]]*\)$SERIAL\([[:space:]]*; serial\)/\1$NUEVO\2/" "$ZONA"
echo "$NOMBRE IN CNAME srv" >> "$ZONA"
named-checkzone "$DOMINIO" "$ZONA" >/dev/null 2>&1 \
    || fallar "La zona DNS resultante no es válida; se restaura la anterior."
rndc reload >/dev/null 2>&1 || fallar "BIND no pudo recargar la zona."

# --- 4. Sitio de Apache ---
sed "s/NOMBRE/$NOMBRE/g" "$PLANTILLA_WEB" > "/etc/apache2/sites-available/$NOMBRE.conf" \
    || fallar "No se pudo crear el sitio de Apache."
HECHO_WEB=1
a2ensite "$NOMBRE.conf" >/dev/null 2>&1 || fallar "No se pudo activar el sitio de Apache."
apache2ctl configtest >/dev/null 2>&1 || fallar "La configuración de Apache no es válida."
systemctl reload apache2 || fallar "Apache no pudo recargarse."

rm -f "$COPIA_ZONA"

# --- Datos de acceso (la contraseña no se guarda en ningún sitio) ---
echo "Cliente '$NOMBRE' creado."
echo "  Web:         http://$NOMBRE.$DOMINIO"
echo "  FTPS:        ftp.$DOMINIO (puerto 21, TLS obligatorio)"
echo "  Usuario:     $NOMBRE"
echo "  Contraseña:  $PASS"
echo "Anota la contraseña ahora: no se guarda en ningún sitio."
