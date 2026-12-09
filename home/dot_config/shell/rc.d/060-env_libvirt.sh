## Default libvirt connection: the system instance, for virsh and the other libvirt clients
## (without it they connect to the session instance of the user and do not see the system VMs)

export LIBVIRT_DEFAULT_URI='qemu:///system'

# vim: set syntax=sh :
