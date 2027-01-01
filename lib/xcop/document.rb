# SPDX-FileCopyrightText: Copyright (c) 2017-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'differ'
require 'nokogiri'
require 'rainbow'
require 'securerandom'
require 'set'
require_relative 'version'

# One document.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2017-2026 Yegor Bugayenko
# License:: MIT
class Xcop::Document
  # Ctor.
  # +path+:: Path of it
  def initialize(path)
    @path = path
  end

  # Is the document well-formed XML? Nokogiri parses in recover mode
  # and never raises, so a broken file yields a rootless document that
  # +to_xml+ renders as an empty declaration; a fatal parse error is
  # the signal that the file is not XML and thus can neither be
  # reformatted nor sensibly compared to its ideal. See #173 and #175.
  def wellformed?
    Nokogiri::XML(File.read(@path)).errors.none?(&:fatal?)
  end

  # Return the difference, if any (empty string if everything is clean).
  def diff(nocolor: false)
    differ(ideal, File.read(@path), nocolor: nocolor)
  end

  # Fixes the document, returning +:fixed+ when the file content
  # changed on disk, +:untouched+ when the file was already canonical,
  # and +:malformed+ when the file is not well-formed XML and thus
  # left on disk exactly as it was.
  def fix
    return :malformed unless wellformed?
    canonical = ideal
    return :untouched if canonical == File.read(@path)
    File.write(@path, canonical)
    :fixed
  end

  # Validates the document against its declared XSD schema, if any.
  # Returns an array of error message strings (empty when valid or no
  # schema declared); a declared but missing schema is itself an error.
  def validate
    xml = Nokogiri::XML(File.read(@path))
    xsd = schema(xml)
    return [] unless xsd
    return ["schema file is absent at #{xsd}"] unless File.exist?(xsd)
    Nokogiri::XML::Schema(File.read(xsd)).validate(xml).map(&:message)
  end

  XSI_NS = 'http://www.w3.org/2001/XMLSchema-instance'.freeze

  XSLT_NS = 'http://www.w3.org/1999/XSL/Transform'.freeze

  PREFIX_LISTS = %w[exclude-result-prefixes extension-element-prefixes].freeze

  private

  # The canonical, well-formatted version of the document.
  def ideal
    xml = Nokogiri::XML(File.read(@path), &:noblanks)
    reshape(xml)
    serialize(xml, unused(xml))
  end

  # Serializes +xml+ and removes from the markup every declaration of
  # the given unused namespace prefixes (+nil+ meaning the default
  # namespace). The substitutions run over the fully serialized XML
  # string, where the same +xmlns:prefix="..."+ pattern a declaration
  # produces may also occur inside CDATA sections, comments and
  # ordinary element text. To keep that application data verbatim, the
  # content of every text, CDATA and comment node is first hidden
  # behind a unique placeholder and restored after the re-parse, so the
  # substitutions can only ever hit real declaration nodes. See #210.
  def serialize(xml, prefixes)
    slots = {}
    token = unclaimed(xml)
    xml.traverse { |node| hide(node, token, slots) }
    text = xml.to_xml(indent: 2)
    prefixes.each do |prefix|
      text =
        if prefix.nil?
          text.gsub(/\s+xmlns="[^"]*"/, '')
        else
          text.gsub(/\s+xmlns:#{Regexp.escape(prefix)}="[^"]*"/, '')
        end
    end
    out = Nokogiri::XML(text, &:noblanks)
    out.traverse { |node| reveal(node, slots) }
    out.to_xml(indent: 2)
  end

  # The random core of the placeholders that hide content: pure ASCII,
  # because +to_xml+ serializes the document in its own declared
  # encoding. A placeholder outside the document's repertoire, such as
  # a private-use character in an ISO-8859-1 document, comes back as a
  # numeric character reference (&#57344;) — and CDATA sections and
  # comments are never entity-decoded on re-parse, so the original
  # content could not be restored and would be silently lost. ASCII
  # round-trips through every encoding libxml2 can emit. The token is
  # random per document and regenerated if any real text, CDATA,
  # comment or attribute value already contains it, so it cannot
  # collide with application data. See #210.
  def unclaimed(xml)
    loop do
      token = "XCOP-HIDE-#{SecureRandom.hex(16)}"
      taken = xml.xpath('//text() | //comment() | //@*')
      return token unless taken.any? { |n| n.content.include?(token) }
    end
  end

  # Hides the content of a single text, CDATA or comment +node+ behind
  # a unique placeholder built from +token+, remembering the original
  # in +slots+. Blank text nodes are left alone: they cannot carry the
  # +xmlns:+ pattern, and they must keep flowing through the +:noblanks+
  # re-parse exactly as they did before.
  def hide(node, token, slots)
    return unless node.text? || node.cdata? || node.comment?
    return if node.content.match?(/\A\s*\z/)
    marker = "#{token}-#{slots.size}-XCOP"
    slots[marker] = node.content
    if node.comment?
      node.native_content = marker
    else
      node.content = marker
    end
  end

  # Restores the original content hidden in +slots+ back into the
  # re-parsed +node+.
  def reveal(node, slots)
    return unless node.text? || node.cdata? || node.comment?
    content = slots[node.content]
    return if content.nil?
    if node.comment?
      node.native_content = content
    else
      node.content = content
    end
  end

  # Rewrites every comment node into one of two canonical shapes so that
  # +diff+ and +--fix+ can report and correct sloppy comment layout. A
  # comment whose text has no end-of-line character is collapsed onto a
  # single line as +<!-- text -->+. A comment whose text spans several
  # lines is re-emitted with +<!--+ and +-->+ each alone on their own
  # line and every body line trimmed to the comment's own indent.
  def reshape(xml)
    xml.traverse do |node|
      next unless node.comment?
      node.native_content = canonical(node)
    end
  end

  # The canonical inner text (the part between +<!--+ and +-->+) for a
  # single comment node, indented to match the node's depth.
  def canonical(node)
    raw = node.content
    body = raw.strip
    return " #{body} " unless raw.include?("\n")
    indent = '  ' * depth(node)
    body = body.split("\n").map { |line| line.strip.empty? ? '' : indent + line.strip }.join("\n")
    "\n#{body}\n#{indent}"
  end

  # The number of ancestor elements of +node+, which equals the number
  # of two-space indentation levels that +to_xml+ places before it.
  def depth(node)
    levels = 0
    parent = node.parent
    while parent && parent.element?
      levels += 1
      parent = parent.parent
    end
    levels
  end

  # Returns the set of namespace prefixes that are declared in +xml+
  # but never referenced by any element or attribute. A +nil+ entry in
  # the set represents the default namespace.
  #
  # A prefix counts as "used" not only when it appears as an element or
  # attribute QName, but also when it is referenced from an attribute
  # value as a +prefix:+ token. XSLT and XPath routinely mention a
  # prefix only inside +select+, +test+, +match+, +as+, +use+ and
  # similar attributes (e.g. +as="xs:integer"+ or +select="eo:foo()"+),
  # so stripping such a "declared but not QName-used" prefix would break
  # the stylesheet. See #161. A prefix is used, too, when it is named in an
  # +exclude-result-prefixes+ or +extension-element-prefixes+ attribute;
  # these list bare prefixes with no colon, so the +prefix:+ scan never
  # catches them, yet XSLT requires every prefix named there to resolve to
  # a declared namespace (dropping the declaration is the static error
  # XTSE0808). The token +#default+ refers to the default namespace. See
  # #165.
  # XSLT can resolve prefixes in XPath expressions supplied at runtime,
  # even when the prefix never appears in the stylesheet itself. See #239.
  # A simplified stylesheet uses a literal result element with an
  # xsl:version attribute as its root (XSLT 1.0, section 2.3).
  def unused(xml)
    return Set.new if xml.at_xpath('/xsl:* | /*[@xsl:version]', 'xsl' => XSLT_NS)
    used = Set.new
    declared = Set.new
    xml.traverse do |node|
      next unless node.is_a?(Nokogiri::XML::Element)
      used << node.namespace.prefix if node.namespace
      node.attribute_nodes.each do |attr|
        used << attr.namespace.prefix if attr.namespace
        attr.value.scan(/([A-Za-z_][\w.-]*):/) { |m| used << m.first }
        next unless PREFIX_LISTS.include?(attr.name)
        attr.value.split.each { |token| used << (token == '#default' ? nil : token) }
      end
      node.namespace_definitions.each { |ns| declared << ns.prefix }
    end
    declared - used
  end

  # Returns the absolute path of the local XSD schema declared by +xml+,
  # or +nil+ when no schema is declared or the declared location is not a
  # local file. The location comes from +xsi:noNamespaceSchemaLocation+
  # or, failing that, from the second token of +xsi:schemaLocation+.
  #
  # A +schemaLocation+ is a URI, not a file path, so a remote schema such
  # as +http://maven.apache.org/xsd/maven-4.0.0.xsd+ (the normal case for
  # Maven +pom.xml+, +settings.xml+ and +site.xml+) must not be treated as
  # a local file. Any location that carries a URL scheme is therefore
  # skipped, leaving only truly local schemas to be validated. See #163.
  def schema(xml)
    root = xml.root
    return unless root
    plain = root.at_xpath('@xsi:noNamespaceSchemaLocation', 'xsi' => XSI_NS)
    mapped = root.at_xpath('@xsi:schemaLocation', 'xsi' => XSI_NS)
    location =
      if plain
        plain.value
      elsif mapped
        mapped.value.split.last
      end
    return unless location
    return if location.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
    File.expand_path(location, File.dirname(@path))
  end

  def differ(ideal, fact, nocolor: false)
    return '' if ideal == fact
    if nocolor
      Differ.diff_by_line(ideal, fact).to_s
    else
      Differ.format = :color
      Differ.diff_by_line(schars(ideal), schars(fact)).to_s
    end
  end

  def schars(text)
    text.gsub("\n", "\\n\n")
  end
end
