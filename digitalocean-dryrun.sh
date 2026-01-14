#!/bin/sh

# digitalocean-dryrun.sh
#
# Fetches droplet metadata and prints the configuration that would be written.

# shellcheck disable=SC2154  # Variables sourced from config file

conf="/usr/local/etc/digitalocean.conf"
metadata_script="/usr/local/sbin/digitalocean-metadata.sh"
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

: "${hostname_conf?Error: 'hostname_conf' not set in ${conf}}"
: "${network_conf?Error: 'network_conf' not set in ${conf}}"
: "${routing_conf?Error: 'routing_conf' not set in ${conf}}"
: "${pub_if?Error: 'pub_if' not set in ${conf}}"
: "${pvt_if?Error: 'pvt_if' not set in ${conf}}"
: "${api_item?Error: 'api_item' not set in ${conf}}"

if [ ! -x "${metadata_script}" ] && [ -x "./digitalocean-metadata.sh" ]; then
	metadata_script="./digitalocean-metadata.sh"
fi
if [ ! -x "${metadata_script}" ]; then
	echo "$0: metadata helper not found or not executable: ${metadata_script}" >&2
	exit 1
fi

use_do_reserved_ip=${use_do_reserved_ip:-0}

metadata_tmp=$(mktemp -t do-metadata) || exit 1
set -- 
if [ "${use_test_fixtures}" -eq 1 ]; then
	set -- "$@" -f ./test/metadata.json
	set -- "$@" -k ./test/metadata-public-keys.txt
	set -- "$@" -u ./test/metadata-user-data.sh
fi
if [ -n "${metadata_file}" ]; then
	set -- "$@" -f "${metadata_file}"
fi
if [ -n "${public_keys_file}" ]; then
	set -- "$@" -k "${public_keys_file}"
fi
if [ -n "${user_data_file}" ]; then
	set -- "$@" -u "${user_data_file}"
fi
if ! "${metadata_script}" "$@" > "${metadata_tmp}"; then
	rm -f "${metadata_tmp}"
	exit 1
fi
# shellcheck source=/dev/null
. "${metadata_tmp}"
rm -f "${metadata_tmp}"

reserved_ipv4_active=0
reserved_ipv6_active=0
if [ "${DO_RESERVED_IPV4_ACTIVE}" = "true" ] && [ -n "${DO_RESERVED_IPV4}" ]; then
	reserved_ipv4_active=1
fi
if [ "${DO_RESERVED_IPV6_ACTIVE}" = "true" ] && [ -n "${DO_RESERVED_IPV6}" ]; then
	reserved_ipv6_active=1
fi

hostname="${DO_HOSTNAME}"
echo "# digitalocean hostname configuration"
echo "hostname=\"${hostname}\""
echo

echo "# digitalocean network configuration"

if [ -n "${DO_PVT_IPV4}" ]; then
	# shellcheck disable=SC2153  # Set via metadata helper output
	echo "ifconfig_${pvt_if}=\"inet ${DO_PVT_IPV4} netmask ${DO_PVT_IPV4_NETMASK}\""
fi
if [ -n "${DO_PVT_IPV6}" ] && [ -n "${DO_PVT_IPV6_CIDR}" ]; then
	echo "ifconfig_${pvt_if}_ipv6=\"inet6 ${DO_PVT_IPV6}/${DO_PVT_IPV6_CIDR}\""
fi

if [ "${reserved_ipv4_active}" -eq 1 ]; then
	echo "reserved_ipv4=\"${DO_RESERVED_IPV4}\""
	echo "floating_ipv4=\"${DO_RESERVED_IPV4}\""
	if [ -n "${DO_ANCHOR_IPV4}" ]; then
		anchor_alias_index="0"
		if [ "${use_do_reserved_ip}" = "1" ]; then
			anchor_alias_index="1"
		fi
		if [ -n "${DO_ANCHOR_IPV4_NETMASK}" ]; then
			echo "ifconfig_${pub_if}_alias${anchor_alias_index}=\"inet ${DO_ANCHOR_IPV4} netmask ${DO_ANCHOR_IPV4_NETMASK}\""
		else
			echo "ifconfig_${pub_if}_alias${anchor_alias_index}=\"inet ${DO_ANCHOR_IPV4}/16\""
		fi
	fi
fi
if [ "${reserved_ipv6_active}" -eq 1 ]; then
	echo "reserved_ipv6=\"${DO_RESERVED_IPV6}\""
	echo "floating_ipv6=\"${DO_RESERVED_IPV6}\""
fi

if [ -n "${DO_PUB_IPV4}" ] && [ -n "${DO_PUB_IPV4_NETMASK}" ]; then
	if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv4_active}" -eq 1 ]; then
		echo "ifconfig_${pub_if}=\"inet ${DO_RESERVED_IPV4} netmask 255.255.255.255\""
		echo "ifconfig_${pub_if}_alias0=\"inet ${DO_PUB_IPV4} netmask ${DO_PUB_IPV4_NETMASK}\""
	else
		echo "ifconfig_${pub_if}=\"inet ${DO_PUB_IPV4} netmask ${DO_PUB_IPV4_NETMASK}\""
	fi
fi
if [ -n "${DO_PUB_IPV6}" ] && [ -n "${DO_PUB_IPV6_CIDR}" ]; then
	if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv6_active}" -eq 1 ]; then
		echo "ifconfig_${pub_if}_ipv6=\"inet6 ${DO_RESERVED_IPV6}/128\""
		echo "ifconfig_${pub_if}_ipv6_alias0=\"inet6 ${DO_PUB_IPV6}/${DO_PUB_IPV6_CIDR}\""
	else
		echo "ifconfig_${pub_if}_ipv6=\"inet6 ${DO_PUB_IPV6}/${DO_PUB_IPV6_CIDR}\""
	fi
fi

echo
echo "# digitalocean routing configuration"
for n in 4 6; do
	if [ "${n}" = "4" ]; then
		gateway="${DO_PUB_IPV4_GW}"
	else
		gateway="${DO_PUB_IPV6_GW}"
	fi
	if [ -n "${gateway}" ]; then
		if [ "${n}" = "4" ]; then
			if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv4_active}" -eq 1 ] && [ -n "${DO_ANCHOR_IPV4_GW}" ]; then
				gateway="${DO_ANCHOR_IPV4_GW}"
			fi
			echo "defaultrouter=\"${gateway}\""
		else
			if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv6_active}" -eq 1 ]; then
				echo "ipv6_defaultrouter=\"-iface ${pub_if}\""
			else
				echo "ipv6_defaultrouter=\"${gateway}\""
			fi
		fi
	fi
done

if [ "${use_do_dns}" = "1" ]; then
	echo
	echo "# resolvconf update (${pub_if})"
	echo "${DO_DNS_NAMESERVERS}" | tr ' ' '\n' | sed '/^$/d; s/^/nameserver /'
fi
