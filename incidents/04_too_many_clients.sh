#!/usr/bin/env bash
# INC-04: Black Friday prep. Ops raises the pool to 50 "for performance" and scales to 3 instances.
sudo sed -i 's/^pool.maximumPoolSize=.*/pool.maximumPoolSize=50/' /etc/accounts-api/app.properties
sudo systemctl restart accounts-api@1
sleep 8
sudo systemctl start accounts-api@2
sleep 8
sudo systemctl start accounts-api@3
sleep 15
echo ">>> $(date +%T) Ticket (P2, ops): 'We scaled accounts-api to 3 instances for Black Friday, but instance 3 keeps restarting.'"
echo ">>> 'And the reporting team can no longer connect to PostgreSQL at all.'  Follow RUNBOOK.md INC-04."
