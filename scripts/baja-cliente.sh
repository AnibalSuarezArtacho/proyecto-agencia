#!/bin/bash
# baja-cliente.sh - Da de baja un cliente del alojamiento web.
# Uso: sudo ./baja-cliente.sh <cliente> [--si]
set -u

DOMINIO="agenciasuarez.lan"
BASE="dc=agenciasuarez,dc=lan"
OU_CLIENTES="ou=clientes,$BASE"
RAIZ="/srv/hosting"
BAJAS="/srv/hosting-bajas"
ZONA="/etc/bind/db.agenciasuarez.lan"
RESERVADOS="srv ns1 ftp www admin root cliente"

fallar() { echo "ERROR: $*" >&2; exit 1; }

# ---- Validaciones (todavía no se toca nada) ----
[ "$(id -u)" -eq 0 ] || fallar "Ejecuta el script con sudo."
{ [ $# -ge 1 ] && [ $# -le 2 ]; } || fallar "Uso: sudo $0 <cliente> [--si]"
N="$1"
{ [[ "$N" =~ ^[a-z][a-z0-9-]{2,19}$ ]] && [[ "$N" != *- ]]; } \
  || fallar "Nombre no válido: '$N'."
for r in $RESERVADOS; do
  [ "$N" = "$r" ] && fallar "'$N' es un nombre reservado."
done

DN="uid=$N,$OU_CLIENTES"
ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$DN" -s base -LLL dn >/dev/null 2>&1 \
  || fallar "El cliente '$N' no existe en LDAP (o LDAP no responde)."

if [ "${2:-}" != "--si" ]; then
  echo "Se dará de baja a '$N': cuenta LDAP, DNS, web de Apache y carpeta."
  echo "Antes se guardará una copia en $BAJAS."
  read -r -p "Escribe el nombre del cliente para confirmar: " RESP
  [ "$RESP" = "$N" ] || fallar "Confirmación incorrecta. No se ha cambiado nada."
fi

# ---- 1. Copia de seguridad de la carpeta ----
if [ -d "$RAIZ/$N" ]; then
  mkdir -p "$BAJAS" && chmod 700 "$BAJAS"
  COPIA="$BAJAS/$N-$(date +%Y%m%d-%H%M%S).tar.gz"
  if tar -czf "$COPIA" -C "$RAIZ" "$N" && tar -tzf "$COPIA" >/dev/null; then
    chmod 600 "$COPIA"
    echo "[1/5] Copia guardada en $COPIA"
  else
    rm -f "$COPIA"
    fallar "No se pudo crear la copia. No se ha borrado nada."
  fi
else
  echo "[1/5] No hay carpeta de hosting; nada que copiar."
fi

# ---- 2. Sitio de Apache ----
if [ -e "/etc/apache2/sites-available/$N.conf" ]; then
  a2dissite "$N" >/dev/null 2>&1
  rm -f "/etc/apache2/sites-available/$N.conf"
  apache2ctl configtest >/dev/null 2>&1 \
    || fallar "Apache no valida su configuración tras quitar el sitio. Revísalo."
  systemctl reload apache2 || fallar "No se pudo recargar Apache."
  echo "[2/5] Sitio de Apache eliminado (los logs se conservan)."
else
  echo "[2/5] No había sitio de Apache."
fi

# ---- 3. Registro DNS ----
if grep -qE "^$N[[:space:]]+IN[[:space:]]+CNAME[[:space:]]" "$ZONA"; then
  SERIAL_ACT=$(awk '/; *serial/ {print $1; exit}' "$ZONA")
  [[ "$SERIAL_ACT" =~ ^[0-9]{10}$ ]] || fallar "No se pudo leer el serial de la zona."
  HOY=$(date +%Y%m%d)
  if [ "${SERIAL_ACT:0:8}" = "$HOY" ]; then
    SERIAL_NUEVO=$((SERIAL_ACT + 1))
  else
    SERIAL_NUEVO="${HOY}01"
  fi
  COPIA_ZONA=$(mktemp)
  cp -p "$ZONA" "$COPIA_ZONA"
  sed -i "/^$N[[:space:]]\+IN[[:space:]]\+CNAME[[:space:]]/d" "$ZONA"
  sed -i "s/^\([[:space:]]*\)$SERIAL_ACT\([[:space:]]*;[[:space:]]*serial\)/\1$SERIAL_NUEVO\2/" "$ZONA"
  if named-checkzone "$DOMINIO" "$ZONA" >/dev/null 2>&1; then
    rndc reload >/dev/null
    rm -f "$COPIA_ZONA"
    echo "[3/5] Registro DNS eliminado (serial $SERIAL_NUEVO)."
  else
    cp -p "$COPIA_ZONA" "$ZONA"
    rm -f "$COPIA_ZONA"
    fallar "La zona resultante no es válida; se restaura la anterior."
  fi
else
  echo "[3/5] No había registro DNS."
fi

# ---- 4. Cuenta LDAP ----
ldapdelete -Q -Y EXTERNAL -H ldapi:/// "$DN" || fallar "No se pudo borrar la cuenta LDAP."
echo "[4/5] Cuenta LDAP eliminada."

# ---- 5. Carpeta de hosting (la copia ya existe) ----
if [ -d "$RAIZ/$N" ]; then
  rm -rf "${RAIZ:?}/$N"
  echo "[5/5] Carpeta $RAIZ/$N eliminada."
else
  echo "[5/5] No había carpeta."
fi

echo
echo "Baja de '$N' completada."
