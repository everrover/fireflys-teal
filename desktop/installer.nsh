; Windows installer additions: let other fileER devices reach the peer port (TLS, 53317 by default) and mDNS
; discovery on private networks. The rule is for fileER.exe only and is removed on uninstall.
!macro customInstall
  nsExec::Exec 'netsh advfirewall firewall delete rule name="fileER"'
  nsExec::Exec 'netsh advfirewall firewall add rule name="fileER" dir=in action=allow program="$INSTDIR\fileER.exe" enable=yes profile=private,domain description="fileER local file sharing (peer port and mDNS discovery)"'
!macroend

!macro customUnInstall
  nsExec::Exec 'netsh advfirewall firewall delete rule name="fileER"'
!macroend
