#!/bin/sh

# digitalocean-metadata.sh
#
# Emits shell variables for droplet metadata (host/network/routing inputs).

# shellcheck disable=SC2154  # Variables sourced from config file

conf="/usr/local/etc/digitalocean.conf"
metadata_file=""
public_keys_file=""
user_data_file=""
use_test_fixtures=0

while getopts "f:k:u:t" opt; do
	case "${opt}" in
	f)
		metadata_file="${OPTARG}"
		;;
	k)
		public_keys_file="${OPTARG}"
		;;
	u)
		user_data_file="${OPTARG}"
		;;
	t)
		use_test_fixtures=1
		;;
	*)
		echo "usage: $0 [-f metadata.json] [-k public_keys] [-u user_data] [-t]" >&2
		exit 2
		;;
	esac
done

shift $((OPTIND - 1))

if [ ! -f "${conf}" ] && [ -f "./digitalocean.conf" ]; then
	conf="./digitalocean.conf"
fi

if [ "${use_test_fixtures}" -eq 1 ] && [ -f "./test/digitalocean.conf" ]; then
	conf="./test/digitalocean.conf"
fi

if [ -f "${conf}" ]; then
	# shellcheck source=/dev/null
	. "${conf}"
else
	echo "$0: unable to load configuration file: ${conf}" >&2
	exit 1
fi

: "${api_item?Error: 'api_item' not set in ${conf}}"
: "${api_url?Error: 'api_url' not set in ${conf}}"

emit_var() {
	name="$1"
	value="$2"
	if [ -z "${value}" ]; then
		escaped=""
	else
		escaped=$(printf "%s" "${value}" | sed 's/\\/\\\\/g; s/"/\\"/g' | /usr/bin/awk 'BEGIN{first=1} {if(!first) printf "\\n"; printf "%s", $0; first=0} END{print ""}')
	fi
	printf '%s="%s"\n' "${name}" "${escaped}"
}

if ! command -v jq >/dev/null 2>&1; then
	echo "$0: jq is required" >&2
	exit 1
fi

json_file=""
cleanup_json=0

if [ -n "${metadata_file}" ]; then
	if [ ! -f "${metadata_file}" ]; then
		echo "$0: metadata file not found: ${metadata_file}" >&2
		exit 1
	fi
	json_file="${metadata_file}"
else
	json_file=$(mktemp -t do-metadata-json) || exit 1
	if ! /usr/bin/fetch -q -o "${json_file}" "${api_url}.json"; then
		rm -f "${json_file}"
		cat "${json_file}"
		echo "$0: unable to fetch ${api_url}.json" >&2
		exit 1
	fi
	cleanup_json=1
fi

json_get() {
	filter="$1"
	jq -r "${filter} // empty" "${json_file}"
}

hostname=$(json_get '.hostname')
pub_ipv4=$(json_get '.interfaces.public[0].ipv4.ip_address')
pub_ipv4_netmask=$(json_get '.interfaces.public[0].ipv4.netmask')
pub_ipv4_gw=$(json_get '.interfaces.public[0].ipv4.gateway')
pub_ipv6=$(json_get '.interfaces.public[0].ipv6.ip_address')
pub_ipv6_cidr=$(json_get '.interfaces.public[0].ipv6.cidr')
pub_ipv6_gw=$(json_get '.interfaces.public[0].ipv6.gateway')

pvt_ipv4=$(json_get '.interfaces.private[0].ipv4.ip_address')
pvt_ipv4_netmask=$(json_get '.interfaces.private[0].ipv4.netmask')
pvt_ipv6=$(json_get '.interfaces.private[0].ipv6.ip_address')
pvt_ipv6_cidr=$(json_get '.interfaces.private[0].ipv6.cidr')

anchor_ipv4=$(json_get '.interfaces.public[0].anchor_ipv4.ip_address')
anchor_ipv4_netmask=$(json_get '.interfaces.public[0].anchor_ipv4.netmask')
anchor_ipv4_gw=$(json_get '.interfaces.public[0].anchor_ipv4.gateway')

reserved_ipv4_active=$(json_get '.reserved_ip.ipv4.active')
reserved_ipv4=$(json_get '.reserved_ip.ipv4.ip_address')
reserved_ipv6_active=$(json_get '.reserved_ip.ipv6.active')
reserved_ipv6=$(json_get '.reserved_ip.ipv6.ip_address')

dns_nameservers=$(jq -r '(.dns.nameservers // []) | join(" ")' "${json_file}")
public_keys=""
user_data=""

if [ -n "${public_keys_file}" ]; then
	if [ ! -f "${public_keys_file}" ]; then
		echo "$0: public keys file not found: ${public_keys_file}" >&2
		exit 1
	fi
	public_keys=$(cat "${public_keys_file}")
else
	public_keys=$(jq -r '(.public_keys // []) | join("\n")' "${json_file}")
fi
if [ -n "${user_data_file}" ]; then
	if [ ! -f "${user_data_file}" ]; then
		echo "$0: user-data file not found: ${user_data_file}" >&2
		exit 1
	fi
	user_data=$(cat "${user_data_file}")
elif [ -z "${metadata_file}" ]; then
	user_data=$(/usr/bin/fetch -q -o - "${api_url}/user-data" 2>/dev/null)
fi

emit_var "DO_HOSTNAME" "${hostname}"
emit_var "DO_PUB_IPV4" "${pub_ipv4}"
emit_var "DO_PUB_IPV4_NETMASK" "${pub_ipv4_netmask}"
emit_var "DO_PUB_IPV4_GW" "${pub_ipv4_gw}"
emit_var "DO_PUB_IPV6" "${pub_ipv6}"
emit_var "DO_PUB_IPV6_CIDR" "${pub_ipv6_cidr}"
emit_var "DO_PUB_IPV6_GW" "${pub_ipv6_gw}"
emit_var "DO_PVT_IPV4" "${pvt_ipv4}"
emit_var "DO_PVT_IPV4_NETMASK" "${pvt_ipv4_netmask}"
emit_var "DO_PVT_IPV6" "${pvt_ipv6}"
emit_var "DO_PVT_IPV6_CIDR" "${pvt_ipv6_cidr}"
emit_var "DO_ANCHOR_IPV4" "${anchor_ipv4}"
emit_var "DO_ANCHOR_IPV4_NETMASK" "${anchor_ipv4_netmask}"
emit_var "DO_ANCHOR_IPV4_GW" "${anchor_ipv4_gw}"
emit_var "DO_RESERVED_IPV4_ACTIVE" "${reserved_ipv4_active}"
emit_var "DO_RESERVED_IPV4" "${reserved_ipv4}"
emit_var "DO_RESERVED_IPV6_ACTIVE" "${reserved_ipv6_active}"
emit_var "DO_RESERVED_IPV6" "${reserved_ipv6}"
emit_var "DO_DNS_NAMESERVERS" "${dns_nameservers}"
emit_var "DO_PUBLIC_KEYS" "${public_keys}"
emit_var "DO_USERDATA" "${user_data}"

if [ "${cleanup_json}" -eq 1 ]; then
	rm -f "${json_file}"
fi
if [ "${use_test_fixtures}" -eq 1 ]; then
	metadata_file="./test/metadata.json"
	public_keys_file="./test/metadata-public-keys.txt"
	user_data_file="./test/metadata-user-data.sh"
fi
