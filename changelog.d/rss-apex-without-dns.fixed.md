- **Subscribing to a feed whose bare domain has no DNS address.** Feed
  addresses are tried without `www.` first. In Lambda, looking up a domain
  that has no address raises a plain `OSError` ("Device or resource busy")
  instead of the resolver's own error, so the retry with `www.` never ran and
  subscribing returned a 500. Every failed lookup now counts as a DNS
  failure, in both the subscribe call and the background fetcher.
