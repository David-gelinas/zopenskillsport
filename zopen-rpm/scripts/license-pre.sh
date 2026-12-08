# License prompt for a pre-install scriptlet (%pre). Pass it to pax2rpm with --pre-script.
# Fails closed: if the answer is not "yes", or there is no terminal to ask on, rpm aborts the install.
cat <<'LICENSE_END'
LICENSE AGREEMENT - [Product / Component Name]

[Insert terms and conditions here]

LICENSE_END
printf 'Do you accept these terms? [yes/no]: '
read ANSWER < /dev/tty
case "$ANSWER" in
  yes|YES|Yes) ;;
  *) echo "License not accepted. Installation cancelled."; exit 1 ;;
esac
