- **Post-deploy mail probe delivers its `mx` leg through Amazon SES when the
  runner cannot reach port 25.** A hosted runner's network can drop outbound
  port 25, which failed the probe on a healthy environment. The leg now opens
  a bare TCP connection first; if nothing answers it hands the same message to
  SES, which delivers to the MX from outside the environment, and raises a
  warning. A refused connection or a failed session is still a failure.
  Terraform adds an SES domain identity for the probe's `mail-admin`
  subdomain and its DKIM records; the deploy role's hand-managed policy needs
  the `ses:` actions now listed in `docs/aws.md` before that apply.
  `--mx-route direct|ses` pins the route for a manual run.
