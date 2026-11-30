module CodeOfConductsHelper
  def code_of_conduct_contact
    href = CodeOfConduct.contact_href
    href ? link_to(CodeOfConduct.contact, href, class: "underline focus-ring rounded-sm") : CodeOfConduct.contact
  end
end
