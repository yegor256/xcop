# SPDX-FileCopyrightText: Copyright (c) 2017-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'minitest/autorun'
require 'nokogiri'
require 'slop'
require 'tmpdir'
require_relative '../lib/xcop/document'

# Test for Document class.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2017-2026 Yegor Bugayenko
# License:: MIT
class TestXcop < Minitest::Test
  def test_basic
    Dir.mktmpdir('test1') do |dir|
      f = File.join(dir, 'a.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<hello>Dude!</hello>\n")
      assert_equal('', Xcop::Document.new(f).diff)
      File.delete(f)
    end
  end

  def test_file_without_tail_eol
    Dir.mktmpdir('test9') do |dir|
      f = File.join(dir, 'no-eol.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<x/>")
      refute_empty(Xcop::Document.new(f).diff)
      File.delete(f)
    end
  end

  def test_fixes_document
    Dir.mktmpdir('test3') do |dir|
      f = File.join(dir, 'bad.xml')
      File.write(f, '<hello>My friend!</hello>')
      Xcop::Document.new(f).fix
      assert_equal('', Xcop::Document.new(f).diff)
      File.delete(f)
    end
  end

  def test_fix_reports_fixed_when_file_rewritten
    Dir.mktmpdir('test_fix_changed') do |dir|
      f = File.join(dir, 'bad.xml')
      File.write(f, '<hello>My friend!</hello>')
      assert_equal(:fixed, Xcop::Document.new(f).fix, 'Expected fix to report :fixed on a file that needed rewriting')
    end
  end

  def test_reports_plain_text_as_not_wellformed
    Dir.mktmpdir('test_not_wellformed') do |dir|
      f = File.join(dir, 'notes.txt')
      File.write(f, "not xml at all\n")
      refute_predicate(
        Xcop::Document.new(f), :wellformed?,
        'Expected a plain text file to be reported as not well-formed XML'
      )
    end
  end

  def test_reports_xml_as_wellformed
    Dir.mktmpdir('test_wellformed') do |dir|
      f = File.join(dir, 'a.xml')
      File.write(f, '<hello>Dude!</hello>')
      assert_predicate(
        Xcop::Document.new(f), :wellformed?,
        'Expected a sloppy but parseable XML file to be reported as well-formed'
      )
    end
  end

  def test_fix_reports_malformed_when_not_wellformed
    Dir.mktmpdir('test_fix_malformed') do |dir|
      f = File.join(dir, 'broken.xml')
      File.write(f, "this is not XML\n")
      assert_equal(
        :malformed,
        Xcop::Document.new(f).fix,
        'Expected fix to report :malformed on a file that is not well-formed XML'
      )
    end
  end

  def test_fix_leaves_malformed_file_untouched
    Dir.mktmpdir('test_fix_keep_malformed') do |dir|
      f = File.join(dir, 'broken.xml')
      File.write(f, "this is not XML\n")
      Xcop::Document.new(f).fix
      assert_equal(
        "this is not XML\n",
        File.read(f),
        'Expected a non-well-formed file to be left untouched by fix'
      )
    end
  end

  def test_fix_reports_untouched_when_file_canonical
    Dir.mktmpdir('test_fix_untouched') do |dir|
      f = File.join(dir, 'good.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<hello>Dude!</hello>\n")
      assert_equal(
        :untouched,
        Xcop::Document.new(f).fix,
        'Expected fix to report :untouched on an already-canonical file'
      )
    end
  end

  def test_fix_removes_unused_namespace
    Dir.mktmpdir('test_ns_unused') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a xmlns:x=\"#1\">\n</a>\n")
      Xcop::Document.new(f).fix
      refute_includes(File.read(f), 'xmlns:x', "Expected unused xmlns:x to be removed, got '#{File.read(f)}'")
    end
  end

  def test_fix_removes_unused_namespace_nested
    Dir.mktmpdir('test_ns_nested') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(
        f,
        "<?xml version=\"1.0\"?>\n<a>\n  <b xmlns:x=\"#1\"/>\n</a>\n"
      )
      Xcop::Document.new(f).fix
      refute_includes(
        File.read(f),
        'xmlns:x',
        "Expected unused xmlns:x on nested element to be removed, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_preserves_used_namespace_on_element
    Dir.mktmpdir('test_ns_used_el') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(
        f,
        "<?xml version=\"1.0\"?>\n<a xmlns:x=\"#1\">\n  <x:child/>\n</a>\n"
      )
      Xcop::Document.new(f).fix
      assert_includes(File.read(f), 'xmlns:x="#1"', "Expected xmlns:x to be preserved, got '#{File.read(f)}'")
    end
  end

  def test_fix_preserves_used_namespace_on_attribute
    Dir.mktmpdir('test_ns_used_attr') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(
        f,
        "<?xml version=\"1.0\"?>\n<a xmlns:y=\"#2\">\n  <b y:attr=\"hi\">text</b>\n</a>\n"
      )
      Xcop::Document.new(f).fix
      assert_includes(File.read(f), 'xmlns:y="#2"', "Expected xmlns:y to be preserved, got '#{File.read(f)}'")
    end
  end

  def test_fix_keeps_runtime_namespaces_in_stylesheets
    Dir.mktmpdir('test_ns_runtime') do |dir|
      f = File.join(dir, 'runtime.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<t:transform xmlns:t="http://www.w3.org/1999/XSL/Transform" xmlns:foo="urn:foo" version="1.0">
  <t:param name="expression"/>
  <t:template match="/" xmlns:dyn="http://exslt.org/dynamic" xmlns:bar="urn:bar">
    <t:value-of select="dyn:evaluate($expression)"/>
  </t:template>
</t:transform>
      XML
      doc = Xcop::Document.new(f)
      doc.fix
      namespaces = Nokogiri::XML(File.read(f)).collect_namespaces
      assert_equal('urn:foo', namespaces['xmlns:foo'], 'The runtime XPath may use a prefix declared at the root')
      assert_equal('urn:bar', namespaces['xmlns:bar'], 'The runtime XPath may use a locally declared prefix')
      assert_empty(doc.diff, 'Formatting the stylesheet again should produce no changes')
    end
  end

  def test_fix_keeps_namespaces_in_simplified_xslt
    Dir.mktmpdir('test_ns_simplified') do |dir|
      f = File.join(dir, 'simplified.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<out t:version="1.0" xmlns:t="http://www.w3.org/1999/XSL/Transform" xmlns:foo="urn:foo">
  <t:value-of select="document('')/*/namespace::*[name()='foo']"/>
</out>
      XML
      doc = Xcop::Document.new(f)
      doc.fix
      uri = Nokogiri::XML(File.read(f)).xpath("string(/*/namespace::*[name()='foo'])")
      assert_equal('urn:foo', uri, 'The simplified stylesheet should still see its namespace at runtime')
      assert_empty(doc.diff, 'Formatting the simplified stylesheet again should produce no changes')
    end
  end

  def test_fix_ignores_nested_xslt_version
    Dir.mktmpdir('test_ns_version') do |dir|
      f = File.join(dir, 'ordinary.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<out version="1.0" xmlns:t="http://www.w3.org/1999/XSL/Transform" xmlns:foo="urn:foo">
  <child t:version="1.0"/>
</out>
      XML
      Xcop::Document.new(f).fix
      refute_includes(File.read(f), 'xmlns:foo', 'Only a root XSLT version attribute identifies a stylesheet')
    end
  end

  def test_fix_keeps_xpath_attribute_namespace
    Dir.mktmpdir('test_ns_used_xpath') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:xs="http://www.w3.org/2001/XMLSchema" version="2.0">
  <xsl:variable name="n" as="xs:integer" select="1"/>
</xsl:stylesheet>
      XML
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        'xmlns:xs=',
        "Expected xmlns:xs referenced only from an XPath attribute to be preserved, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_keeps_function_call_namespace
    Dir.mktmpdir('test_ns_used_fn') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:eo="urn:eo" version="2.0">
  <xsl:value-of select="eo:foo(.)"/>
</xsl:stylesheet>
      XML
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        'xmlns:eo=',
        "Expected xmlns:eo referenced only from a function call to be preserved, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_keeps_exclude_result_prefixes_namespace
    Dir.mktmpdir('test_ns_used_erp') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:xs="http://www.w3.org/2001/XMLSchema" exclude-result-prefixes="xs" version="2.0">
  <xsl:template match="/"/>
</xsl:stylesheet>
      XML
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        'xmlns:xs=',
        "Expected xmlns:xs named in exclude-result-prefixes to be preserved, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_keeps_extension_prefixes_namespace
    Dir.mktmpdir('test_ns_used_eep') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" xmlns:my="urn:my" extension-element-prefixes="my" version="2.0">
  <xsl:template match="/"/>
</xsl:stylesheet>
      XML
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        'xmlns:my=',
        "Expected xmlns:my named in extension-element-prefixes to be preserved, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_preserves_xmlns_like_text_in_cdata
    Dir.mktmpdir('test_ns_cdata') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(
        f,
        "<?xml version=\"1.0\"?>\n<root xmlns:spare=\"urn:spare\"><![CDATA[keep xmlns:spare=\"literal\"]]></root>\n"
      )
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        '<![CDATA[keep xmlns:spare="literal"]]>',
        "Expected the CDATA content to survive fix verbatim, got '#{File.read(f)}'"
      )
      refute_includes(
        File.read(f),
        'xmlns:spare="urn:spare"',
        "Expected the unused xmlns:spare declaration to be removed, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_preserves_xmlns_like_element_text
    Dir.mktmpdir('test_ns_text') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<root xmlns:spare=\"urn:spare\"> xmlns:spare=\"literal\" </root>\n")
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        ' xmlns:spare="literal" ',
        "Expected the element text to survive fix verbatim, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_preserves_xmlns_like_comment_text
    Dir.mktmpdir('test_ns_comment') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, <<-XML)
<?xml version="1.0"?>
<root xmlns:spare="urn:spare">
  <!-- xmlns:spare="literal" -->
</root>
      XML
      Xcop::Document.new(f).fix
      assert_includes(
        File.read(f),
        '<!-- xmlns:spare="literal" -->',
        "Expected the comment to survive fix verbatim, got '#{File.read(f)}'"
      )
    end
  end

  def test_fix_preserves_xmlns_like_cdata_in_latin
    Dir.mktmpdir('test_ns_latin') do |dir|
      f = File.join(dir, 'ns.xml')
      File.binwrite(f, <<-XML)
<?xml version="1.0" encoding="ISO-8859-1"?>
<root xmlns:spare="urn:spare">
  <![CDATA[keep xmlns:spare="literal"]]>
  <!-- keep xmlns:spare="literal" -->
</root>
      XML
      Xcop::Document.new(f).fix
      content = File.binread(f)
      assert_includes(
        content,
        '<![CDATA[keep xmlns:spare="literal"]]>',
        "Expected the CDATA content to survive fix in a Latin-1 document, got '#{content}'"
      )
      assert_includes(
        content,
        '<!-- keep xmlns:spare="literal" -->',
        "Expected the comment to survive fix in a Latin-1 document, got '#{content}'"
      )
      refute_includes(
        content,
        'xmlns:spare="urn:spare"',
        "Expected the unused xmlns:spare declaration to be removed, got '#{content}'"
      )
      refute_includes(
        content,
        '&#',
        "Expected no numeric character references in a Latin-1 document, got '#{content}'"
      )
      refute_includes(
        content,
        'XCOP-HIDE',
        "Expected no placeholder to leak into a Latin-1 document, got '#{content}'"
      )
    end
  end

  def test_fix_preserves_non_ascii_in_latin
    Dir.mktmpdir('test_ns_latin_bytes') do |dir|
      f = File.join(dir, 'ns.xml')
      File.binwrite(f, <<-XML)
<?xml version="1.0" encoding="ISO-8859-1"?>
<root xmlns:spare="urn:spare">
  <![CDATA[r\xE9sum\xE9 xmlns:spare="literal"]]>
  <!-- r\xE9sum\xE9 xmlns:spare="literal" -->
</root>
      XML
      Xcop::Document.new(f).fix
      content = File.binread(f)
      assert_includes(
        content,
        "<![CDATA[r\xE9sum\xE9 xmlns:spare=\"literal\"]]>".b,
        "Expected the CDATA bytes to survive fix byte-exact, got #{content.inspect}"
      )
      assert_includes(
        content,
        "<!-- r\xE9sum\xE9 xmlns:spare=\"literal\" -->".b,
        "Expected the comment bytes to survive fix byte-exact, got #{content.inspect}"
      )
      refute_includes(
        content,
        '&#',
        "Expected no numeric character references in a Latin-1 document, got #{content.inspect}"
      )
    end
  end

  def test_fix_idempotent_in_latin
    Dir.mktmpdir('test_ns_latin_idem') do |dir|
      f = File.join(dir, 'ns.xml')
      File.binwrite(f, <<-XML)
<?xml version="1.0" encoding="ISO-8859-1"?>
<root xmlns:spare="urn:spare"><![CDATA[keep]]><!-- keep --></root>
      XML
      assert_equal(:fixed, Xcop::Document.new(f).fix)
      assert_equal(:untouched, Xcop::Document.new(f).fix, 'Expected the second fix to leave the file untouched')
      assert_equal('', Xcop::Document.new(f).diff, 'Expected an empty diff after fix of a Latin-1 document')
    end
  end

  def test_fix_preserves_xmlns_like_cdata_in_cyrillic
    Dir.mktmpdir('test_ns_koi8') do |dir|
      f = File.join(dir, 'ns.xml')
      doc = <<-XML
<?xml version="1.0" encoding="KOI8-R"?>
<root xmlns:spare="urn:spare">
  <![CDATA[резюме xmlns:spare="literal"]]>
  <!-- резюме xmlns:spare="literal" -->
</root>
      XML
      File.binwrite(f, doc.encode('KOI8-R'))
      Xcop::Document.new(f).fix
      content = File.binread(f)
      assert_includes(
        content,
        '<![CDATA[резюме xmlns:spare="literal"]]>'.encode('KOI8-R').b,
        "Expected the CDATA content to survive fix byte-exact in a KOI8-R document, got #{content.inspect}"
      )
      assert_includes(
        content,
        '<!-- резюме xmlns:spare="literal" -->'.encode('KOI8-R').b,
        "Expected the comment content to survive fix byte-exact in a KOI8-R document, got #{content.inspect}"
      )
      refute_includes(
        content,
        'xmlns:spare="urn:spare"'.encode('KOI8-R').b,
        "Expected the unused xmlns:spare declaration to be removed in a KOI8-R document, got '#{content}'"
      )
      refute_includes(
        content,
        '&#',
        "Expected no numeric character references in a KOI8-R document, got #{content.inspect}"
      )
      refute_includes(
        content,
        'XCOP-HIDE',
        "Expected no placeholder to leak into a KOI8-R document, got #{content.inspect}"
      )
    end
  end

  def test_diff_flags_unused_namespace
    Dir.mktmpdir('test_ns_diff') do |dir|
      f = File.join(dir, 'ns.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a xmlns:x=\"#1\">\n</a>\n")
      refute_empty(
        Xcop::Document.new(f).diff(nocolor: true),
        'Expected non-empty diff for a document with an unused namespace'
      )
    end
  end

  XSI = 'http://www.w3.org/2001/XMLSchema-instance'.freeze
  PERSON_XSD = <<-XSD.freeze
<?xml version="1.0"?>
<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
  <xs:element name="person">
    <xs:complexType>
      <xs:sequence>
        <xs:element name="name" type="xs:string"/>
      </xs:sequence>
    </xs:complexType>
  </xs:element>
</xs:schema>
  XSD

  def test_xsd_validation_detects_invalid_xml
    Dir.mktmpdir('test_xsd_invalid') do |dir|
      File.write(File.join(dir, 'schema.xsd'), PERSON_XSD)
      xml = File.join(dir, 'bad.xml')
      File.write(xml, <<-XML)
<?xml version="1.0"?>
<person xmlns:xsi="#{XSI}" xsi:noNamespaceSchemaLocation="schema.xsd">
</person>
      XML
      refute_empty(Xcop::Document.new(xml).validate, 'Expected XSD errors for invalid XML')
    end
  end

  def test_xsd_validation_passes_for_valid_xml
    Dir.mktmpdir('test_xsd_valid') do |dir|
      File.write(File.join(dir, 'schema.xsd'), PERSON_XSD)
      xml = File.join(dir, 'good.xml')
      File.write(xml, <<-XML)
<?xml version="1.0"?>
<person xmlns:xsi="#{XSI}" xsi:noNamespaceSchemaLocation="schema.xsd">
  <name>John</name>
</person>
      XML
      assert_empty(Xcop::Document.new(xml).validate, 'Expected no XSD errors for valid XML')
    end
  end

  def test_xsd_validation_skipped_when_no_schema
    Dir.mktmpdir('test_xsd_absent') do |dir|
      f = File.join(dir, 'plain.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<root/>\n")
      assert_empty(Xcop::Document.new(f).validate, 'Expected no XSD errors when no schema declared')
    end
  end

  def test_xsd_validation_reports_missing_schema
    Dir.mktmpdir('test_xsd_missing') do |dir|
      xml = File.join(dir, 'orphan.xml')
      File.write(xml, <<-XML)
<?xml version="1.0"?>
<person xmlns:xsi="#{XSI}" xsi:noNamespaceSchemaLocation="absent.xsd">
</person>
      XML
      refute_empty(Xcop::Document.new(xml).validate, 'Missing XSD schema cannot be silently ignored')
    end
  end

  def test_xsd_validation_skipped_for_remote_schema
    Dir.mktmpdir('test_xsd_remote') do |dir|
      xml = File.join(dir, 'pom.xml')
      File.write(xml, <<-XML)
<?xml version="1.0"?>
<project xmlns="http://maven.apache.org/POM/4.0.0" xmlns:xsi="#{XSI}"
  xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 http://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
</project>
      XML
      assert_empty(
        Xcop::Document.new(xml).validate,
        'Expected no XSD errors when schemaLocation points at a remote URL'
      )
    end
  end

  def test_xsd_skipped_for_remote_plain_schema
    Dir.mktmpdir('test_xsd_remote_plain') do |dir|
      xml = File.join(dir, 'doc.xml')
      File.write(xml, <<-XML)
<?xml version="1.0"?>
<person xmlns:xsi="#{XSI}" xsi:noNamespaceSchemaLocation="https://example.com/person.xsd">
</person>
      XML
      assert_empty(
        Xcop::Document.new(xml).validate,
        'Expected no XSD errors when noNamespaceSchemaLocation points at a remote URL'
      )
    end
  end

  def test_fix_collapses_single_line_comment
    Dir.mktmpdir('test_comment_single') do |dir|
      f = File.join(dir, 'c.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a>\n  <!--   text   -->\n</a>\n")
      Xcop::Document.new(f).fix
      got = File.read(f)
      assert_includes(got, '<!-- text -->', "Expected single-line comment to be collapsed, got '#{got}'")
    end
  end

  def test_fix_reshapes_multi_line_comment
    Dir.mktmpdir('test_comment_multi') do |dir|
      f = File.join(dir, 'c.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a>\n  <!-- line1\n       line2 -->\n</a>\n")
      Xcop::Document.new(f).fix
      assert_equal(
        "<?xml version=\"1.0\"?>\n<a>\n  <!--\n  line1\n  line2\n  -->\n</a>\n",
        File.read(f),
        "Expected multi-line comment to be reshaped, got '#{File.read(f)}'"
      )
    end
  end

  def test_diff_flags_messy_comment
    Dir.mktmpdir('test_comment_diff') do |dir|
      f = File.join(dir, 'c.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a>\n  <!--messy-->\n</a>\n")
      refute_empty(
        Xcop::Document.new(f).diff(nocolor: true),
        'Expected non-empty diff for a document with a badly formatted comment'
      )
    end
  end

  def test_fix_leaves_canonical_comments_untouched
    Dir.mktmpdir('test_comment_ok') do |dir|
      f = File.join(dir, 'c.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a>\n  <!-- text -->\n  <!--\n  line1\n  line2\n  -->\n</a>\n")
      assert_equal(:untouched, Xcop::Document.new(f).fix, 'Expected already-canonical comments to be left untouched')
    end
  end

  def test_diff_leaves_no_open_handle
    Dir.mktmpdir('test_diff_leak') do |dir|
      f = File.join(dir, 'a.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a/>\n")
      Xcop::Document.new(f).diff
      leaked = ObjectSpace.each_object(File).count { |io| !io.closed? && io.path == f }
      assert_equal(0, leaked, 'Diffing cannot leave the file handle open')
    end
  end

  def test_validate_leaves_no_open_handle
    Dir.mktmpdir('test_validate_leak') do |dir|
      f = File.join(dir, 'a.xml')
      File.write(f, "<?xml version=\"1.0\"?>\n<a/>\n")
      Xcop::Document.new(f).validate
      leaked = ObjectSpace.each_object(File).count { |io| !io.closed? && io.path == f }
      assert_equal(0, leaked, 'Validating cannot leave the file handle open')
    end
  end
end
