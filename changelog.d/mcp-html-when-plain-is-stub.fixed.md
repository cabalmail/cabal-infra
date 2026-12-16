- **MCP `get_message` no longer hides content that is only in the HTML.**
  When a message's plain-text alternative is empty, or the HTML has at least
  eight distinct words the plain text never uses (URLs aside), the body is
  the HTML converted to text instead. USPS Informed Delivery's digest, whose
  plain part leaves out the package section, now shows it. Converted HTML
  also keeps image alt text (`[image: ...]`, where some shops name the item
  bought), drops invisible preheader padding, shows each link target once,
  and leaves out link targets over 500 characters, so tracking links no
  longer push the content past `max_chars`.
