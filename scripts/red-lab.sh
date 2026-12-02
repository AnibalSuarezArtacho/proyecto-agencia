#!/bin/bash
# Crea la red del laboratorio: puente br-agencia (srv) y namespace "cliente".
set -e
ip link show br-agencia &>/dev/null || ip link add br-agencia type bridge
ip addr show dev br-agencia | grep -q 192.168.77.10 || ip addr add 192.168.77.10/24 dev br-agencia
ip link set br-agencia up
ip netns list | grep -qw cliente || ip netns add cliente
if ! ip link show veth-br &>/dev/null; then
  ip link add veth-cli type veth peer name veth-br
  ip link set veth-cli netns cliente
  ip link set veth-br master br-agencia
fi
ip link set veth-br up
ip netns exec cliente ip addr show dev veth-cli | grep -q 192.168.77.20 || ip netns exec cliente ip addr add 192.168.77.20/24 dev veth-cli
ip netns exec cliente ip link set veth-cli up
ip netns exec cliente ip link set lo up
echo "Red del laboratorio lista"
