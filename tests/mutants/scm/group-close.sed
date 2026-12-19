# the linked workspace is closed with --group: the option that closes the primary workspace and every linked one, which the fake herdr refuses
s/herdr workspace close "\${worker\[close_workspace\]}"/herdr workspace close --group "${worker[close_workspace]}"/
