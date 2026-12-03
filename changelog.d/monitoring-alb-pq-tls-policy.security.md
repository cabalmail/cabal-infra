- **Hybrid post-quantum key exchange on the monitoring load balancer.** The
  monitoring ALB's HTTPS listener moves from
  `ELBSecurityPolicy-TLS13-1-2-2021-06` to
  `ELBSecurityPolicy-TLS13-1-2-PQ-2025-09`: the same TLS 1.2/1.3 protocols
  and ciphers, with ML-KEM hybrid groups offered to TLS 1.3 clients that ask
  for them. No change for an environment with monitoring off.
