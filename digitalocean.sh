#!/bin/sh

# digitalocean.sh
#
# Creates system configuration files based on droplet metadata.
#
# Author: Morgan Davis (https://github.com/morganwdavis)
# Version: 1.2.0
# Current version and docs: https://github.com/morganwdavis/freebsd-digitalocean
#
# !!! WARNING !!! WARNING !!! WARNING !!!
#
# Overwrites files in /etc/rc.conf.d specified in the local configuration file

# shellcheck disable=SC2312  # Piped commands intentionally use exit status of last command
# shellcheck disable=SC2154  # Variables sourced from config file
# Local configuration file
conf="/usr/local/etc/digitalocean.conf"
metadata_script="/usr/local/sbin/digitalocean-metadata.sh"

if [ ! -f "${conf}" ] && [ -f "./digitalocean.conf" ]; then
	conf="./digitalocean.conf"
fi

if [ -f "${conf}" ]; then
	# shellcheck source=/dev/null
	# shellcheck disable=SC2034  # Variables used throughout script
	. "${conf}"
else
	echo "$0: unable to load configuration file: ${conf}" >&2
	exit 1
fi

# Verify required variables from config
: "${hostname_conf?Error: 'hostname_conf' not set in ${conf}}"
: "${network_conf?Error: 'network_conf' not set in ${conf}}"
: "${routing_conf?Error: 'routing_conf' not set in ${conf}}"
: "${pub_if?Error: 'pub_if' not set in ${conf}}"
: "${pvt_if?Error: 'pvt_if' not set in ${conf}}"
if [ ! -x "${metadata_script}" ] && [ -x "./digitalocean-metadata.sh" ]; then
	metadata_script="./digitalocean-metadata.sh"
fi
if [ ! -x "${metadata_script}" ]; then
	echo "$0: metadata helper not found or not executable: ${metadata_script}" >&2
	exit 1
fi

metadata_tmp=$(mktemp -t do-metadata) || exit 1
if ! "${metadata_script}" > "${metadata_tmp}"; then
	rm -f "${metadata_tmp}"
	echo "$0: unable to retrieve metadata" >&2
	exit 1
fi
# shellcheck source=/dev/null
. "${metadata_tmp}"
rm -f "${metadata_tmp}"

#
# update hostid; needed for deploying from snapshots
#

hostid=$(/bin/kenv -q smbios.system.uuid)
if [ -e /etc/hostid ]; then
	echo "current hostID = $(cat /etc/hostid)"
fi
echo "new hostID = $hostid"
echo "$hostid" > /etc/hostid

#
# Update hosts file
#

update_hosts() {
	if [ -n "${hosts_file}" ]; then
		host_addr="$1"
		host_name="$2"

		if [ ! -e "${hosts_file}" ]; then
			touch "${hosts_file}" || return 1
		fi

		if grep -q "${host_name}" "${hosts_file}"; then
			sed -r -i '' "/${host_name}/s/^[0-9a-f\.:]+/${host_addr}/" "${hosts_file}"
		else
			echo "${host_addr}	${host_name}" >> "${hosts_file}"
		fi
	fi
}

#
# Set hostname
#

echo "# digitalocean hostname configuration" > "${hostname_conf}"

hostname="${DO_HOSTNAME}"
echo "Configuring DigitalOcean droplet for ${hostname}"
echo "hostname=\"${hostname}\"" >> "${hostname_conf}"

#
# Set networking
#

echo "# digitalocean network configuration" > "${network_conf}"

reserved_ipv4_active=0
reserved_ipv6_active=0
if [ "${DO_RESERVED_IPV4_ACTIVE}" = "true" ] && [ -n "${DO_RESERVED_IPV4}" ]; then
	reserved_ipv4_active=1
fi
if [ "${DO_RESERVED_IPV6_ACTIVE}" = "true" ] && [ -n "${DO_RESERVED_IPV6}" ]; then
	reserved_ipv6_active=1
fi

if [ -n "${DO_PVT_IPV4}" ]; then
	# shellcheck disable=SC2153  # Set via metadata helper output
	echo "ifconfig_${pvt_if}=\"inet ${DO_PVT_IPV4} netmask ${DO_PVT_IPV4_NETMASK}\"" >> "${network_conf}"
	update_hosts "${DO_PVT_IPV4}" "DO_PVT_IPV4"
fi
if [ -n "${DO_PVT_IPV6}" ] && [ -n "${DO_PVT_IPV6_CIDR}" ]; then
	echo "ifconfig_${pvt_if}_ipv6=\"inet6 ${DO_PVT_IPV6}/${DO_PVT_IPV6_CIDR}\"" >> "${network_conf}"
	update_hosts "${DO_PVT_IPV6}" "DO_PVT_IPV6"
fi

if [ -n "${DO_PUB_IPV4}" ] && [ -n "${DO_PUB_IPV4_NETMASK}" ]; then
	if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv4_active}" -eq 1 ]; then
		echo "ifconfig_${pub_if}=\"inet ${DO_RESERVED_IPV4} netmask 255.255.255.255\"" >> "${network_conf}"
		echo "ifconfig_${pub_if}_alias0=\"inet ${DO_PUB_IPV4} netmask ${DO_PUB_IPV4_NETMASK}\"" >> "${network_conf}"
	else
		echo "ifconfig_${pub_if}=\"inet ${DO_PUB_IPV4} netmask ${DO_PUB_IPV4_NETMASK}\"" >> "${network_conf}"
	fi
	update_hosts "${DO_PUB_IPV4}" "DO_PUB_IPV4"
fi
if [ -n "${DO_PUB_IPV6}" ] && [ -n "${DO_PUB_IPV6_CIDR}" ]; then
	if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv6_active}" -eq 1 ]; then
		echo "ifconfig_${pub_if}_ipv6=\"inet6 ${DO_RESERVED_IPV6}/128\"" >> "${network_conf}"
		echo "ifconfig_${pub_if}_ipv6_alias0=\"inet6 ${DO_PUB_IPV6}/${DO_PUB_IPV6_CIDR}\"" >> "${network_conf}"
	else
		echo "ifconfig_${pub_if}_ipv6=\"inet6 ${DO_PUB_IPV6}/${DO_PUB_IPV6_CIDR}\"" >> "${network_conf}"
	fi
	update_hosts "${DO_PUB_IPV6}" "DO_PUB_IPV6"
fi

#
# Support reserved IP by adding anchor IP
#

for n in 4 6; do
	if [ "${n}" = "4" ] && [ "${reserved_ipv4_active}" -eq 1 ]; then
		fip="${DO_RESERVED_IPV4}"
		aip="${DO_ANCHOR_IPV4}"
		anchor_gw4="${DO_ANCHOR_IPV4_GW}"
		v=""
		if [ "${n}" = "6" ]; then
			v="${n}"
		fi

		echo "reserved_ipv${n}=\"${fip}\"" >> "${network_conf}"
		update_hosts "${fip}" "DO_RESERVED_IPV${n}"

		# Note: keeping legacy floating_ip variable for backward compatibility
		echo "floating_ipv${n}=\"${fip}\"" >> "${network_conf}"
		update_hosts "${fip}" "DO_FLOATING_IPV${n}"

		if [ -n "${aip}" ]; then
			anchor_alias_index="0"
			if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv4_active}" -eq 1 ]; then
				anchor_alias_index="1"
			fi
			if [ -n "${DO_ANCHOR_IPV4_NETMASK}" ]; then
				echo "ifconfig_${pub_if}_alias${anchor_alias_index}=\"inet${v} ${aip} netmask ${DO_ANCHOR_IPV4_NETMASK}\"" >> "${network_conf}"
			else
				echo "ifconfig_${pub_if}_alias${anchor_alias_index}=\"inet${v} ${aip}/16\"" >> "${network_conf}"
			fi
			update_hosts "${aip}" "DO_ANCHOR_IPV${n}"
		fi
	fi
done

if [ "${reserved_ipv6_active}" -eq 1 ]; then
	echo "reserved_ipv6=\"${DO_RESERVED_IPV6}\"" >> "${network_conf}"
	update_hosts "${DO_RESERVED_IPV6}" "DO_RESERVED_IPV6"

	# Note: keeping legacy floating_ip variable for backward compatibility
	echo "floating_ipv6=\"${DO_RESERVED_IPV6}\"" >> "${network_conf}"
	update_hosts "${DO_RESERVED_IPV6}" "DO_FLOATING_IPV6"
fi

#
# Set routing
#

echo "# digitalocean routing configuration" > "${routing_conf}"
for n in 4 6; do
	if [ "${n}" = "4" ]; then
		gateway="${DO_PUB_IPV4_GW}"
	else
		gateway="${DO_PUB_IPV6_GW}"
	fi
	if [ -n "${gateway}" ]; then
		if [ "${n}" = "4" ]; then
			if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv4_active}" -eq 1 ] && [ -n "${anchor_gw4}" ]; then
				gateway="${DO_ANCHOR_IPV4_GW}"
			fi
			echo "defaultrouter=\"${gateway}\"" >> "${routing_conf}"
		else
			if [ "${use_do_reserved_ip}" = "1" ] && [ "${reserved_ipv6_active}" -eq 1 ]; then
				echo "ipv6_defaultrouter=\"-iface ${pub_if}\"" >> "${routing_conf}"
			else
				echo "ipv6_defaultrouter=\"${gateway}\"" >> "${routing_conf}"
			fi
		fi
		update_hosts "${gateway}" "DO_GW_IPV${n}"
	fi
done

#
# Set nameservers
#

if [ "${use_do_dns}" = "1" ]; then
	echo "${DO_DNS_NAMESERVERS}" | tr ' ' '\n' | sed '/^$/d; s/^/nameserver /' | /sbin/resolvconf -a "${pub_if}"
fi

#
# Merge public keys with droplet_user's authorized keys (if user exists)
#

if [ -n "${droplet_user}" ]; then
	du=$(eval echo "~${droplet_user}")
	if [ -d "${du}" ]; then
		ssh_dir="${du}/.ssh"
		auth_keys="${ssh_dir}/authorized_keys"
		do_keys="${DO_PUBLIC_KEYS}"

		# Create .ssh directory if it doesn't exist
		if [ ! -d "${ssh_dir}" ]; then
			if ! mkdir -m 700 "${ssh_dir}"; then
				echo "Failed to create ${ssh_dir}" >&2
				exit 1
			fi
			if ! chown "${droplet_user}" "${ssh_dir}"; then
				echo "Failed to chown ${ssh_dir}" >&2
				exit 1
			fi
		fi

		# Fetch and merge public keys
		me=$(basename -- "$0")
		do_keys_tmp=$(mktemp -t "${me}") || exit 1
		if [ -n "${do_keys}" ]; then
			printf '%b\n' "${do_keys}" > "${do_keys_tmp}"
		else
			: > "${do_keys_tmp}"
		fi

		# Append existing authorized_keys if present
		if [ -f "${auth_keys}" ]; then
			cat "${auth_keys}" >> "${do_keys_tmp}"
		fi

		# Write unique sorted keys and set permissions
		sort -u "${do_keys_tmp}" > "${auth_keys}"
		rm "${do_keys_tmp}"

		if ! chown "${droplet_user}" "${auth_keys}"; then
			echo "Failed to chown ${auth_keys}" >&2
			exit 1
		fi
		if ! chmod 600 "${auth_keys}"; then
			echo "Failed to chmod ${auth_keys}" >&2
			exit 1
		fi
	fi
fi

#
# Run commands provided via 'user-data'
#

userdata=""
if [ -n "${DO_USERDATA}" ]; then
	userdata=$(printf '%b' "${DO_USERDATA}")
fi

if [ -n "${userdata}" ]; then
	userscript=$(mktemp -t userdata) || exit 1
	echo "${userdata}" > "${userscript}"
	if ! /bin/sh "${userscript}"; then
		echo "Warning: user-data script failed" >&2
	fi
	rm "${userscript}"
fi
