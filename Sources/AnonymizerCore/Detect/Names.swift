import Foundation
import NaturalLanguage

/// People, companies and places in sentences, without a language model.
enum Names {
    private static let namePart = "(?:(?:von|van|de|der|den|zu|zum|di|del|della|la|le|da|dos|al|el|bin|ten|ter)\\s+){0,2}\\p{Lu}[\\p{L}'’]+(?:-\\p{Lu}[\\p{L}'’]+)*"
    private static let titles = "(?:(?:Prof|Dr|Dipl|Ing|med|phil|rer|nat|jur|h\\.\\s?c|Mag|MBA|M\\.?Sc|B\\.?Sc|LL\\.M)\\.?(?:-|\\s+)?)*"

    struct Rule { let regex: NSRegularExpression, group: Int, category: Category, rank: Int, multi: Bool }
    static let rules: [Rule] = [
        // The line above a street and a town.
        .init(regex: re("(?m)^[ \\t]*(?:(?:An|Herrn?|Frau|Mr\\.?|Mrs\\.?|Ms\\.?)[ ])?(\\p{Lu}[\\p{L}'’.-]+(?:[ ](?:von|van|de|der|zu))?(?:[ ]\\p{Lu}[\\p{L}'’.-]*){1,3})[ \\t]*\\r?\\n(?=[ \\t]*(?:\\d{1,5}[a-z]?[ ]\\p{Lu}[^\\n]{3,60}\\n[^\\n]{2,60}\\b\\d{5}\\b|\\p{Lu}[^\\n]{3,60}[ ]\\d{1,4}[ ]?[a-zA-Z]?[ \\t]*\\r?\\n[ \\t]*(?:\\p{Lu}{1,2}-)?\\d{4,5}[ ]\\p{Lu}))"), group: 1, category: .person, rank: 47, multi: true),
        // WhatsApp and other chats: "[13.03.26, 10:15:12] Jaro: Ja", "3/13/26, 10:15 AM - Jaro Falk: Yes"
        .init(regex: re("(?m)^[\\u200E\\u200F]?\\[?\\d{1,4}[./-]\\d{1,2}[./-]\\d{2,4},[ \\u202F]\\d{1,2}[:.]\\d{2}(?:[:.]\\d{2})?(?:[ \\u202F]?[AaPp]\\.?[Mm]\\.?)?\\]?[ ](?:[-–][ ])?~?[\\u200E\\u202F ]?((?!INFO|WARN|ERROR|DEBUG|TRACE|FATAL)[^:\\n\\[\\]]{2,60}?):[ ]"), group: 1, category: .person, rank: 69, multi: true),
        // "Frau Dr. Yılmaz-Hoffmann", "Mr. O'Neill"
        .init(regex: re("(?<![\\p{L}])(?:Herrn?|Frau|Fr\\.|Hr\\.|Familie|Fam\\.|Eheleute|Mr\\.?|Mrs\\.?|Ms\\.?|Miss|Mx\\.?|Sir|Madame|Monsieur|Mme\\.?|Mlle\\.?|Señora?|Sra?\\.|Signora?|Sig\\.(?:ra)?|Dhr\\.|Mevr\\.|Pan[i]?)\\s+\(titles)((?:\\p{Lu}\\.[ ]?){0,3}\(namePart)(?:[^\\S\\n]+\(namePart)){0,3})"), group: 1, category: .person, rank: 68, multi: true),
        .init(regex: re("(?<![\\p{L}])(?:(?:Dr|Prof|Ofc|Sgt|Lt|Capt|Det|Insp|Cpl|Rev|Hon|Gov|Sen|Rep)\\.|(?:Judge|Justice|Officer|Detective|Sergeant|Reverend|Pastor|Pfarrer(?:in)?|Richter(?:in)?|Staatsanw(?:alt|ältin)|Kommissar(?:in)?|Bürgermeister(?:in)?)[ ](?=(?:\\p{Lu}\\.[ ])?\\p{Lu}[\\p{L}'’-]+(?![\\p{L}]))|Dipl\\.?-?[ ]?(?:Ing|Kfm|Kffr|Psych|Inf|Inform|Math|Phys|Päd|Biol|Chem|Des|Betriebsw)\\.?(?:[ ]\\((?:FH|TU|BA|Univ\\.)\\))?)\\s*\(titles)((?:\\p{Lu}\\.[ ]?){0,3}\(namePart)(?:[^\\S\\n]+\(namePart)){0,2})"), group: 1, category: .person, rank: 67, multi: true),
        // "Hallo Tobias,", "Dear Ms Smith,"
        .init(regex: re("(?m)^\\s*(?:Hallo|Hi|Hey|Liebe[rs]?|Dear|Hello|Bonjour|Cher|Chère|Hola|Querid[oa]|Ciao|Moin|Servus|Guten (?:Tag|Morgen|Abend)|Good (?:morning|afternoon|evening))\\s+((?!Herr|Frau|Mr|Ms|Mrs|Sir|Madam|Damen|All|Team|zusammen|everyone|there)\(namePart)(?:\\s+\(namePart)){0,2})\\s*[,!\\n]"), group: 1, category: .person, rank: 66, multi: true),
        // "Viele Grüße\nTobias Falk"
        .init(regex: re("(?:Grü(?:ß|ss)e[n]?|Gruß|Gruss|[Rr]egards|Best|Cheers|Sincerely|Yours truly|Many thanks|Thanks|Danke|Hochachtungsvoll|Cordialement|Saludos|Cordiali saluti|LG|VG|MfG|Your)\\s*[,.!]?[^\\S\\n]*\\n(?:[^\\S\\n]*\\n){0,4}[^\\S\\n]*(\(titles)\(namePart)(?:[^\\S\\n](?:\\p{Lu}\\.[^\\S\\n])?\(namePart)){0,3})[^\\S\\n]*(?=\\n|\\z|,)"), group: 1, category: .person, rank: 66, multi: true),
        // "Created by Jonas Falk on 12/3/24", "@author", "Copyright (c) 2024 …"
        .init(regex: re("(?:[Cc]reated by|[Ww]ritten by|[Aa]uthor(?:s|ed by)?:?|@author|[Mm]aintainer:?|[Mm]odified by|Erstellt von|Bearbeitet von|Geschrieben von|Autor(?:in)?:|Unterzeichnet von|[Ss]igned(?:-off)?[- ][Bb]y:?|Co-authored-by:|Committer:)\\s+(\(namePart)(?:[^\\S\\n](?:\\p{Lu}\\.[^\\S\\n])?\(namePart)){0,3})"), group: 1, category: .person, rank: 66, multi: true),
        .init(regex: re("(?:Copyright|©|\\(c\\))\\s*(?:\\([cC]\\)|©)?\\s*(?:\\d{4}(?:\\s*[-–,]\\s*\\d{4})*)?,?\\s+(?:by\\s+)?(\\p{Lu}[\\p{L}'’.&-]+(?:\\s\\p{Lu}?[\\p{L}'’.&-]+){0,4})"), group: 1, category: .organization, rank: 48, multi: true),
        // "Müller & Söhne GmbH", "Contoso Ltd."
        .init(regex: re("(?<![\\p{L}])((?:\\p{Lu}[\\p{L}\\d'’.-]*|\\d{1,6}[\\p{L}]*)(?:\\s(?:&|und|and|\\+|für|of|the|der|e)?\\s?[\\p{Lu}\\d][\\p{L}\\d'’.-]*){0,5}\\s(?:GmbH(?:\\s?&\\s?Co\\.?\\s?KGa?A?)?|gGmbH|AG(?:\\s?&\\s?Co\\.?\\s?KGa?A?)?|SE(?:\\s?&\\s?Co\\.?\\s?KGa?A?)?|KG|KGaA|OHG|GbR|e\\.\\s?V\\.|eG|e\\.\\s?K\\.|UG(?:\\s\\(haftungsbeschränkt\\))?|mbH|Inc\\.?|LLC|L\\.L\\.C\\.|Ltd\\.?|Limited|PLC|plc|LLP|Corp\\.?|Corporation|Co\\.|S\\.?A\\.?(?:S|R\\.?L\\.?)?|S\\.?L\\.?|S\\.?p\\.?A\\.?|S\\.?r\\.?l\\.?|B\\.?V\\.?|N\\.?V\\.?|ApS|A/S|AB|Oy|Sp\\.\\s?z\\s?o\\.\\s?o\\.|Pty\\.?\\sLtd\\.?|Foundation|Stiftung|Verein))(?![\\p{L}])"), group: 1, category: .organization, rank: 65, multi: false),
        // "Goethe-Grundschule", "Klinikum Nord", "Universität Kassel"
        .init(regex: re("(?<![\\p{L}])((?:\\p{Lu}[\\p{L}-]+-)?(?:Grundschule|Realschule|Gesamtschule|Gymnasium|Klinikum|Krankenhaus|Universität|Hochschule|Sparkasse|Volksbank|Amtsgericht|Landgericht|Finanzamt|Stadtwerke|Kindergarten|Kita|Praxis|Kanzlei|Autohaus|Apotheke)\\s(?!(?:Dr|Prof|Dipl)\\b)\\p{Lu}[\\p{L}-]+(?:\\s(?!(?:HRB|HRA|GnR|VR|PR)\\b)\\p{Lu}[\\p{L}-]+)?|\\p{Lu}[\\p{L}]+(?:-\\p{Lu}[\\p{L}]+)*-(?:Grundschule|Schule|Realschule|Gesamtschule|Gymnasium|Klinik|Klinikum|Krankenhaus|Universität|Hochschule|Stiftung|Apotheke)|\\p{Lu}[\\p{L}'’.-]+(?:\\s\\p{Lu}[\\p{L}'’.-]+){0,3}\\s(?:University|College|Hospital|Infirmary|Clinic|Surgery|Medical Cent(?:er|re)|Health Cent(?:er|re)|Pharmacy|High School|Elementary School|Academy|Institute|Bank))(?![\\p{L}])"), group: 1, category: .organization, rank: 63, multi: false),
    ]
    private static let word = "\\p{Lu}[\\p{Ll}'’]{2,}(?:-\\p{Lu}\\p{Ll}+)?"
    /// Places where a name stands, but other words too: they only count for a word that no dictionary knows.
    private static let careful: [NSRegularExpression] = [
        // "Danke Tunde!", "Hey Jonte, …" in the middle of a text
        "(?<!\\p{L})(?:[Dd]anke(?: dir)?|[Tt]hanks|[Tt]hank you|Hallo|Hey|Hi|Hello|Moin|Ciao|Servus|Liebe[rs]?|Dear),?[ ](\(word))(?=[ ]*(?:[!,.?:;)]|$))",
        // "zum Geburtstag von Jonte", "Jonte's birthday"
        "(?:Geburtstag|Hochzeit|Taufe|Trauung|Beerdigung|Einschulung|Konfirmation|Kommunion|Abitur|birthday|wedding|funeral|graduation)[ ](?:von|of|for)[ ](\(word))(?!\\p{L})",
        "(?<!\\p{L})(\(word))[’']s[ ](?:birthday|wedding|funeral|graduation|mother|father|mum|mom|dad|wife|husband|brother|sister|boss)\\b",
        // "seine Tochter Ilvy", "my colleague Padraig"
        "(?<!\\p{L})(?:[Mm]eine?|[Dd]eine?|[Ss]eine?|[Ii]hre?|[Uu]nsere?|[Ee]uer|[Mm]y|[Yy]our|[Hh]is|[Hh]er|[Oo]ur|[Tt]heir)[mnrs]?[ ](?:Frau|Mann|Sohn|Tochter|Bruder|Schwester|Mutter|Vater|Oma|Opa|Tante|Onkel|Cousine?|Neffe|Nichte|Freund|Freundin|Kollege|Kollegen|Kollegin|Chef|Chefin|Nachbar|Nachbarin|wife|husband|son|daughter|brother|sister|mother|father|aunt|uncle|cousin|nephew|niece|friend|girlfriend|boyfriend|colleague|boss|neighbou?r|roommate|landlord)[ ](\(word))(?!\\p{L})",
        // "Vater: Orhan", "Mann (Minh)"
        "(?<!\\p{L})(?:Mann|Frau|Sohn|Tochter|Bruder|Schwester|Mutter|Vater|Oma|Opa|Tante|Onkel|Enkel(?:in)?|Partner(?:in)?|[Ww]ife|[Hh]usband|[Ss]on|[Dd]aughter|[Bb]rother|[Ss]ister|[Mm]other|[Ff]ather|[Pp]artner)(?::[ ]?|[ ]\\()(\(word))(?![\\p{L}-])",
        // "Gutachter Falko Renner", "coach Ngozi"
        "(?<!\\p{L})(?:Gutachter(?:in)?|Sachverständiger?|Notar(?:in)?|Rechtsanw(?:alt|ältin)|RA(?:in)?|Architekt(?:in)?|Hausmeister(?:in)?|Trainer(?:in)?|Mitschüler(?:in)?|Klassenlehrer(?:in)?|(?:Protokoll|Schrift|Geschäfts)führer(?:in)?|Vorsitzende[rn]?|Zeug(?:e|in)|Ansprechpartner(?:in)?|Sachbearbeiter(?:in)?|Moderator(?:in)?|Nachbar(?:n|in)?|Kollegen?|Kollegin|[Cc]olleague|[Ww]itness|[Aa]ttorney|[Ll]awyer|[Cc]oach|[Tt]eacher|[Nn]urse|[Oo]fficer|[Dd]etective|[Nn]eighbou?r)[ ](?!Dipl|Prof|Ing\\b)(\(word)(?:[ ]\(word))?)(?![\\p{L}-]|\\.-)",
        // "Patient: Okafor, Tunde, geb. …"
        "(?<!\\p{L})(?:Patient(?:in)?|Name|Kunde|Kundin|Mandant(?:in)?|Versicherte[rn]?|Mitarbeiter(?:in)?|Schüler(?:in)?|Bewerber(?:in)?|Mieter(?:in)?|Employee|Client|Student|Customer|Tenant|Insured|Member|Re):[ ]*(\(word),[ ]\(word))(?![\\p{L}-])",
        // "Mara Wiesner (geb. Lindqvist)"
        "(?<!\\p{L})(?:geb\\.|geborene[rn]?|née|nee|born)[ ](\(word))(?=[ ]*(?:[),.;]|$)|[ ](?:am|in|on)[ ])",
        // "bei Wiesner/Okafor klingeln"
        "(?<!\\p{L})(?:bei|Klingel:?|Klingelschild:?|Briefkasten:?)[ ](\(word))(?=(?:[ ]?/[ ]?\(word))?[ ](?:klingeln|läuten))", "/[ ]?(\(word))(?=[ ](?:klingeln|läuten))",
        // "Kd-Nr 88213377 Wiesner" at the end of a bank transfer
        "(?:Nr\\.?|Nummer|No\\.?)[ ]?(?=[\\w./-]*\\d{3})[\\w./-]+[ ](\(word))[ ]*$",
    ].map { re($0) }
    /// "Fitnessstudio „Körperwerk“"
    private static let quotedFirm = re("(?<!\\p{L})(?:\\p{L}*(?:studio|restaurant|café|hotel|praxis|kanzlei|firma|verein|kita|kindergarten|gasthaus|gasthof|pension|bäckerei|apotheke|brauerei|werkstatt|salon))[ ][„“\"»']([^„“”\"«»'\\n]{2,40})[“”\"«']", [.caseInsensitive])
    private static func re(_ p: String, _ o: NSRegularExpression.Options) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    /// Given names that are common enough to recognise a person by, most common spelling first.
    static let given: Set<String> = Set("""
    Aaron Abdul Abdullah Achim Ada Adam Adele Adelheid Adem Adnan Adrian Adriana Agnes Agnieszka Ahmad Ahmed Ahmet Aileen Aisha Alan Albert Alberto Alejandra Alejandro Aleksandra Alena Alessandra Alessandro Alessia Alex Alexander Alexandra Alexandre Alexandru Alexis Alfonso Alfred Ali Alice Alicia Alina Aline Alisa Alison Allison Alma Alois Alva Alwin Amalia Amanda Amelia Amelie Amin Amina Amir Amira Amy Ana Anastasia Anders Andre André Andrea Andreas Andrei Andrej Andrew Andrzej Andy Angela Angelika Angelina Angelo Anika Anita Anja Anke Ann Anna Annabell Anne Annegret Anneliese Annemarie Annett Annette Annika Anouk Ansgar Anthony Antje Antoine Anton Antonia Antonio Anya Ariana Arjun Armin Arne Arno Arnold Arthur Artur Arturo Astrid Attila Aurora Ava Axel Ayla Ayşe Aylin Aziz Baptiste Barbara Bärbel Barbra Bartosz Bastian Beate Beatrice Beatrix Beatriz Ben Benedikt Benjamin Benno Bente Berkay Bernadette Bernard Bernd Bernhard Bert Bertha Berthold Bettina Bianca Bilal Birgit Birgitt Birte Björn Bob Bodo Boris Brandon Brenda Brian Brigitte Britta Brittany Bruce Bruno Burak Burkhard Calvin Camila Camille Can Cara Carina Carl Carla Carlo Carlos Carmen Carol Carola Carolin Carolina Caroline Carolyn Carsten Caspar Catharina Catherine Cathrin Cecilia Cedric Celina Celine Cem Chantal Charles Charlotte Chiara Chloe Chloé Christa Christel Christian Christiane Christin Christina Christine Christof Christoph Christophe Christopher Claire Clara Clark Claudia Claudio Claus Clemens Cleo Colin Conny Connor Conrad Constantin Constanze Cora Cordula Corinna Cornelia Cornelius Craig Cristian Cristina Curt Cynthia Dagmar Daisy Damian Dan Dana Daniel Daniela Daniele Danielle Danny Daria Dariusz David Dawid Dean Debora Deborah Denise Deniz Dennis Derek Derya Detlef Diana Diane Diego Dieter Dietmar Dietrich Dilara Dimitri Dina Dirk Dmitri Dominic Dominik Dominika Dominique Donald Donna Dora Doris Dorothea Dorothee Dorothy Douglas Dustin Dylan Eberhard Eckart Eckhard Edda Edeltraud Edgar Edith Edmund Eduard Eduardo Edward Edwin Eileen Ekaterina Ela Elaine Eleanor Elena Eleni Elfriede Elias Elif Elisa Elisabeth Elise Elizabeth Elke Ella Ellen Elli Elsa Elsbeth Else Elvira Emil Emilia Emilie Emily Emine Emir Emma Emmanuel Emre Enrico Enrique Eric Erica Erich Erik Erika Erin Ernst Erwin Esra Esther Ethan Eugen Eugene Eva Evelin Evelyn Ewa Fabian Fabienne Fabio Falk Fatih Fatima Fatma Federica Federico Felicitas Felix Ferdinand Fernanda Fernando Filip Filippo Finn Fiona Florence Florentine Florian Franca Frances Francesca Francesco Francis Francisca Francisco Franco François Frank Franz Franziska Fred Freddy Frederic Frederick Frederik Frida Frieda Friedhelm Friedrich Friederike Fritz Gabriel Gabriela Gabriele Gabriella Gareth Gary Geert Geoffrey Georg George Georgia Georgios Gerald Geraldine Gerard Gerd Gerda Gerhard Gerlinde Gero Gertrud Giacomo Gianluca Gianni Gina Giorgio Giovanna Giovanni Gisela Giulia Giuseppe Gloria Gordon Goran Götz Graham Greta Greg Gregor Gregory Grzegorz Gudrun Guido Guillaume Guillermo Gunda Gunnar Gunter Günter Günther Gustav Hakan Halil Hanna Hannah Hanne Hannelore Hannes Hans Harald Hardy Harold Harriet Harry Hartmut Hasan Hassan Hatice Heather Hector Hedwig Heidemarie Heidi Heike Heiko Heiner Heinrich Heinz Helen Helena Helene Helga Helge Hella Helmut Hendrik Henning Henri Henrik Henrike Henry Herbert Heribert Hermann Hilda Hilde Hildegard Holger Horst Howard Hubert Hugo Humphrey Hüseyin Ian Ibrahim Ida Igor Ilka Ilona Ilse Imke Ina Ines Inga Inge Ingeborg Ingo Ingrid Irena Irene Irina Iris Irma Irmgard Isa Isaac Isabel Isabell Isabella Isabelle Ismail Ivan Ivana Ivo Iwona Jack Jackson Jacob Jacqueline Jacques Jakob Jakub Jamal James Jamie Jan Jana Jane Janet Janice Janina Janine Janis Jannik Janusz Jared Jasmin Jasmine Jason Javier Jay Jean Jeanette Jeff Jeffrey Jenna Jennifer Jenny Jens Jeremias Jeremy Jerome Jerry Jesper Jessica Jesus Jill Jim Jo Joachim Joan Joana Joanna Joanne João Jochen Joe Joel Joey Johan Johann Johanna Johannes John Johnny Jon Jonas Jonathan Jordi Jörg Jorge José Josef Josefine Joseph Josephine Josh Joshua Joyce Juan Juana Judith Judy Jule Julia Julian Juliana Juliane Julie Julien Juliet Julius Jürgen Jutta Kai Kamil Karen Karim Karin Karina Karl Karla Karolina Karoline Karsten Kaspar Katarina Katarzyna Kate Katharina Käthe Katherine Kathleen Kathrin Kathryn Kathy Katie Katja Katrin Kay Keith Kelly Kemal Ken Kenneth Kerstin Kevin Khaled Kilian Kim Kira Kirsten Klara Klaudia Klaus Knut Konrad Konstantin Kornelia Kristian Kristin Kristina Kristof Krystyna Krzysztof Kurt Kyle Lara Larissa Larry Lars Lasse Laszlo László Laura Laurence Laurent Laurin Lea Leah Lena Leni Lennard Lennart Leo Leon Leona Leonard Leonardo Leonie Leonora Leopold Leslie Levin Lia Liam Lidia Liesel Lili Lilian Liliana Lilli Lilly Lily Lina Linda Lindsay Linus Lisa Lisbeth Liselotte Livia Liza Loïc Lore Lorena Lorenz Lorenzo Loretta Lothar Lotta Lotte Louis Louisa Louise Luc Luca Lucas Lucia Lucie Lucy Ludger Ludmila Ludwig Luigi Luis Luisa Luise Luiz Lukas Łukasz Luke Lutz Lydia Lynn Maciej Madeleine Mads Magdalena Magnus Mahmoud Maike Maja Malena Malgorzata Małgorzata Malte Mandy Manfred Manuel Manuela Mara Marc Marcel Marcella Marcelo Marcin Marco Marcos Marcus Marek Mareike Maren Margaret Margarete Margarethe Margarita Margit Margot Margret Maria Mariam Marian Mariana Marianne Marie Marika Marike Marina Mario Marion Marisa Marius Mariusz Marlene Marlies Marlis Marlon Marta Marten Martha Martin Martina Mary Maryam Massimo Mateo Mateusz Mathias Mathieu Mathilda Mathilde Matilda Matteo Matthew Matthias Matti Maurice Mauricio Mauro Max Maxim Maximilian Maya Megan Mehmet Meike Melanie Melek Melina Melinda Melissa Merle Mert Meryem Mia Michael Michaela Michał Micha Michel Michele Michelle Miguel Mike Mikkel Mila Milan Milena Miles Milo Mina Miranda Mireille Miriam Mirjam Mirko Miroslav Mohamed Mohammad Mohammed Moira Mona Monica Monika Monique Morgan Moritz Muhammad Muhammed Murat Mustafa Nadia Nadine Nadja Nancy Naomi Natalia Natalie Natascha Natasha Nathalie Nathan Neil Nele Nelly Nelson Nesrin Nicholas Nick Nico Nicola Nicolas Nicole Niels Niklas Nikola Nikolai Nikolas Nikolaus Nils Nina Noah Noel Noemi Nora Norbert Norma Norman Olaf Ole Oleg Olga Oliver Olivia Olivier Omar Omer Ömer Orhan Orlando Oscar Oskar Osman Oswald Otmar Ottmar Otto Owen Özlem Pablo Paola Paolo Pascal Pascale Patricia Patrick Patrizia Paul Paula Paulina Pauline Paulo Pavel Pawel Paweł Pedro Peggy Penelope Per Peter Petra Philip Philipp Philippa Philippe Phillip Phoebe Pia Pierre Pietro Piotr Priscilla Priya Rachel Radoslav Rafael Raffaele Rahel Raimund Rainer Ralf Ralph Ramon Ramona Randy Raphael Raphaela Rashid Raul Ravi Raymond Rebecca Rebekka Regina Reiner Reinhard Reinhold Remo Renata Renate René Renee Ricarda Ricardo Riccardo Richard Rick Ricky Rita Robert Roberta Roberto Robin Rodrigo Roger Roland Rolf Roman Romy Ron Ronald Ronja Ronny Rosa Rosalie Rosemarie Rosita Rosmarie Roswitha Roxana Roy Ruben Rudi Rudolf Rupert Ruth Ryan Sabina Sabine Sabrina Said Salma Salvatore Sam Samantha Sami Samira Samuel Sandra Sandro Sandy Santiago Sara Sarah Sascha Saskia Scott Sean Sebastian Selena Selim Selina Selma Serena Sergej Sergei Sergio Serkan Severin Seyma Shannon Sharon Shirley Sibel Sibylle Sieglinde Siegfried Siegmund Sigrid Silas Silke Silvan Silvia Silvio Simon Simona Simone Sina Sinan Sofia Sofie Sönke Sonia Sonja Sophia Sophie Sören Stacy Stanislaw Stanley Stefan Stefania Stefanie Stefano Steffen Steffi Stella Stephan Stephanie Stephen Steve Steven Stewart Stuart Sue Suleyman Süleyman Susan Susanna Susanne Suzanne Svea Sven Svenja Svetlana Swantje Sylvia Sylvie Tabea Tamara Tamer Tania Tanja Tara Tarek Tarik Tatiana Tatjana Ted Teresa Terry Thea Theo Theodor Theresa Therese Thilo Thomas Thorben Thorsten Tiago Tibor Till Tilman Tim Timo Timothy Tina Tino Tobias Todd Tom Tomas Tomasz Tommy Toni Tony Torben Torsten Tracy Tristan Trudy Udo Ulf Uli Ulla Ulli Ulrich Ulrike Umut Ursula Ute Uta Uwe Valentin Valentina Valeria Valerie Vanessa Vera Verena Veronica Veronika Victor Victoria Viktor Viktoria Vincent Vincenzo Viola Violetta Virginia Vito Vivian Vivien Vladimir Volker Volkmar Walburga Waldemar Walter Waltraud Wanda Wayne Wendelin Wendy Wenzel Werner Wiebke Wilfried Wilhelm Wilhelmine Willi William Willy Winfried Wladimir Wojciech Wolf Wolfgang Wolfram Xaver Xavier Yannick Yannik Yasemin Yasmin Yasmine Yavuz Yılmaz Yusuf Yves Yvette Yvonne Zacharias Zainab Zeynep Zoe Zoé Zoey
    Anneke Annik Annemieke Finja Fenja Falko Tunde Jonte Quirin Dagny Wibke Torvald Tendai Hauke Priyanka Bartek Femke Sanne Maaike Marieke Joost Jeroen Maarten Pieter Sjoerd Wouter Bram Thijs Solveig Ingvild Astri Bjarne
    Eivind Halvor Håkon Haakon Kjell Kjetil Leif Marit Oddvar Ragnar Ragnhild Sigurd Siv Snorre Steinar Terje Trond Tormod Tove Vidar Aino Aleksi Antti Eero Eino Hannele Heikki Ilkka Jukka Juhani Kaisa Kalle Katri Kirsi
    Marjatta Mika Mikko Minna Outi Paavo Pekka Petteri Pirjo Päivi Riikka Ritva Sanna Satu Seppo Sirpa Taina Tapio Tarja Teemu Tiina Tuomas Tuula Väinö Veikko Ville Bartłomiej Beata Bogdan Bogusław Bożena Czesław Dorota
    Elżbieta Grażyna Halina Ireneusz Jacek Jadwiga Jarosław Jerzy Jolanta Kazimierz Kinga Leszek Mirosław Mieczysław Przemysław Radosław Rafał Ryszard Sławomir Stanisław Stanisława Szymon Tadeusz Urszula Wiesław Wiesława
    Witold Władysław Włodzimierz Zbigniew Zdzisław Zofia Zuzanna Zygmunt Bohdan Bohumil Božena Dalibor Dragan Dragana Dušan Gordana Hynek Ivica Jaromír Jaroslav Jindřich Jovan Jovana Květa Ladislav Libuše Ljubica Lubomír
    Milica Miloš Mirjana Nenad Ondřej Petar Predrag Radek Radomir Ratko Rostislav Slavica Slobodan Snežana Srđan Stjepan Tihomir Václav Vesna Vladimír Vladislav Vojislav Vojtěch Zdeněk Zdenka Zlatko Zoran Zvonimir Željko
    Borislav Desislava Georgi Ivaylo Kaloyan Krasimir Plamen Rumen Stefka Todor Tsvetan Yordan Anatoly Anatoli Arkadi Denys Dmitry Dmytro Evgeni Evgeny Fyodor Galina Gennady Hryhoriy Iryna Kateryna Ksenia Larisa Lyudmila
    Maksym Mykola Mykhailo Nadezhda Natalya Nataliia Oksana Oleh Oleksandr Oleksandra Oleksii Olena Polina Raisa Roksolana Ruslan Semyon Sergey Serhii Stanislav Svitlana Taras Tatyana Tetiana Timur Valeriy Vasily Vasyl
    Viktoriia Vitaliy Volodymyr Vyacheslav Yaroslav Yelena Yevgeny Yevhen Yulia Yuliia Yuri Yuriy Zhanna Abdoulaye Abiodun Abimbola Adaeze Adebayo Adeola Adewale Adunni Akinyi Akua Amadou Amara Aminata Ayodele Babatunde
    Bamidele Boubacar Chiamaka Chidi Chidinma Chinedu Chinwe Chioma Chukwuemeka Damilola Ebele Efua Ekow Emeka Fatoumata Folake Folasade Funmilayo Ibrahima Ifeanyi Ifeoma Ikechukwu Jabari Kofi Kwabena Kwame Kwasi Lamine
    Mamadou Mariama Moussa Ngozi Nkechi Nneka Nnamdi Obinna Olufemi Olumide Oluwaseun Ousmane Sekou Siphiwe Sipho Tariro Temitope Thabo Thandiwe Themba Uchenna Wanjiru Yetunde Zodwa Aarav Abhishek Aditi Aditya Ajay Akash
    Akshay Amit Amrita Anand Ananya Aniket Anil Anirudh Anjali Ankita Ankit Anupam Aparna Arvind Ashish Ashok Ashwin Bhavna Chandra Deepak Deepika Devi Dhruv Dinesh Divya Ganesh Gaurav Gayatri Girish Gopal Govind Harish
    Hemant Ishaan Jagdish Jayesh Jyoti Kamal Kamala Karthik Kavita Kiran Krishna Lakshmi Lalit Madhav Madhuri Mahesh Manish Manoj Meena Meera Mohan Mukesh Nandini Naveen Neeraj Neha Nikhil Nitin Padma Pallavi Pankaj Parvati
    Pooja Prakash Pranav Prasad Prashant Radha Raghav Rahul Raj Rajesh Rajiv Rakesh Ramesh Rekha Ritu Rohan Rohit Sachin Sandeep Sangeeta Sanjay Sanjeev Santosh Sarita Satish Shalini Shankar Shilpa Shreya Shruti Siddharth
    Sneha Sridhar Srinivas Subhash Sudhir Sumit Sunil Sunita Suresh Swati Uday Usha Varun Vidya Vijay Vikas Vikram Vinay Vinod Vishal Vivek Yash Abdelkader Abdallah Abdulrahman Adel Afaf Ahlam Aicha Alaa Amal Ammar Anas
    Anwar Ashraf Asmaa Ayman Aymen Basma Bassam Bouchra Dalia Driss Ebtisam Eman Fadi Fahad Faisal Farid Farida Faten Fatiha Fawzia Ghassan Habib Hadi Hafsa Haitham Hala Hamid Hamza Hanan Hani Haris Hatem Hayat Heba Hicham
    Houda Huda Hussam Hussein Ibtissam Ihab Ilyas Iman Imane Issam Jamila Jihad Karima Khadija Khalid Khalil Laila Lamia Latifa Lubna Maha Majid Malek Manal Marwan Medhat Mounir Mourad Nabil Naima Najwa Nawal Nizar Noura
    Osama Othman Rabia Rachid Rania Rasha Reem Rida Riyad Saadia Sahar Salah Salim Samir Sanaa Shadi Sherif Siham Souad Soufiane Tahar Tariq Wafa Waleed Walid Wissam Yassin Youssef Yousef Zakaria Zaki Zeinab Ziad Zineb
    Zouhair Alper Asuman Aslı Atilla Ayhan Aykut Aynur Aysel Ayten Bahar Banu Barış Belgin Beyza Bülent Burcu Büşra Canan Cansu Cemal Cemil Cengiz Cihan Çağla Çiğdem Didem Dilek Doğan Ebru Emel Ender Engin Enes Ercan Erdal
    Erdem Erkan Erol Eylem Ferhat Fevzi Filiz Fikret Funda Gamze Gizem Gökhan Gülay Gülcan Güler Gülsen Gülşen Gürkan Hakkı Halime Handan Havva Hülya İbrahim İlker İlknur İpek İrem İsmail Kadir Kaan Kerem Koray Kübra Kürşat
    Leyla Levent Melike Meltem Meral Merve Metin Musa Muzaffer Nalan Nazan Nazlı Necati Nermin Neslihan Nihat Nilgün Nilüfer Nuray Nurcan Nuri Okan Oktay Onur Oya Özcan Özge Özgür Pelin Pınar Ramazan Recep Reyhan Rıza Sabri
    Salih Sedat Sedef Seher Selçuk Selda Semra Serap Serdar Serhat Serpil Sevda Sevgi Sevil Sezer Songül Şahin Şebnem Şenol Şerife Şükrü Taner Tarık Tayfun Tolga Tugba Tuğba Tülay Tuncay Turgut Tülin Uğur Ufuk Ümit Ümmü Veli
    Volkan Yeliz Yıldız Zehra Zeki Zerrin Zühal Akiko Akira Ayaka Ayumi Chiyo Daichi Daisuke Eiji Emiko Fumiko Haruka Haruki Haruto Hideo Hideki Hiroko Hiroshi Hiroyuki Hitomi Isamu Kaito Kaori Katsumi Kazuko Kazuo Keiko
    Kenichi Kenji Kenta Koji Kumiko Makoto Mariko Masahiro Masako Masao Masashi Mayumi Megumi Michiko Midori Mitsuko Miyuki Naoki Naoko Natsumi Noboru Nobuko Noriko Osamu Reiko Ryo Ryota Sachiko Sakura Satoshi Sayuri Shigeru
    Shinji Shizuka Shota Takahiro Takashi Takeshi Takumi Tatsuya Tetsuya Tomoko Toshiko Tsubasa Yasuko Yoko Yoshiko Yui Yuki Yukiko Yumi Yumiko Yusuke Yuta Yuto Xiaoming Xiulan Xiuying Yichen Zihan Haoran Jiahao Jiayi Junjie
    Lihua Meiling Mingxia Weiming Xinyi Yifan Yuxuan Zhiwei Zixuan Eun-ji Haeun Hyun-woo Ji-hoon Ji-woo Jihoon Jiwoo Jisoo Min-jun Minjun Minseo Seo-yeon Seojun Soo-jin Sumin Yejin Anh Dũng Hoang Huong Huy Khanh Linh Ngoc
    Nhung Phuong Quang Quynh Thao Thuy Trang Trinh Tuan Xuan Aoife Aisling Bronagh Cathal Ciara Cian Ciarán Conor Cormac Dara Declan Diarmuid Eamon Eilidh Eimear Eoin Fergal Fergus Fiadh Fionn Fionnuala Gráinne Iain Ieuan
    Lorcan Mairead Malachy Maeve Niamh Nuala Oisín Oonagh Órla Orla Padraig Pádraig Ruairi Ruaridh Saoirse Seamus Séamus Seán Sinead Sinéad Siobhan Siobhán Sorcha Tadhg Angharad Carys Cerys Dafydd Delyth Dilys Emrys Geraint
    Gethin Glenys Gwen Gwendolen Gwyneth Huw Idris Iestyn Lowri Llewellyn Mair Meirion Myfanwy Nerys Rhian Rhiannon Rhodri Rhys Sian Siân Tomos Adélaïde Adrien Agathe Amandine Anaïs Ambre Apolline Arnaud Audrey Aurélie
    Aurélien Axelle Bastien Bénédicte Benoît Bérénice Blandine Capucine Cédric Céline Clément Clémence Corentin Corinne Cyril Delphine Didier Édouard Élise Élodie Éloïse Émile Émilie Étienne Eugénie Fabien Fabrice Félix
    Franck Frédéric Frédérique Gaël Gaëlle Geneviève Gérard Ghislaine Gilles Grégoire Gwenaëlle Hélène Hervé Honoré Hugues Inès Jérémie Jérôme Joël Josiane Juliette Justine Karine Laetitia Laure Léa Léo Lucien Ludovic Maëlle
    Magali Manon Margaux Marguerite Marjorie Martine Mathéo Maxime Mélanie Mélissa Michaël Michèle Mickaël Muriel Myriam Nadège Noémie Océane Odile Patrice Perrine Pierrick Quentin Raphaël Régine Régis Rémi Rémy Romain
    Roxane Sandrine Sébastien Ségolène Séverine Solène Solenn Stéphane Stéphanie Sylvain Tanguy Théo Théodore Thibault Thibaut Thierry Timothée Valérie Véronique Victoire Virginie Yann Adriano Agnese Alberta Alessio Alfredo
    Andreina Annalisa Antonella Arianna Assunta Biagio Carmela Caterina Cinzia Cosimo Cristiano Davide Domenico Donatella Donato Elisabetta Emanuele Enzo Ettore Fabrizio Fiorella Flavio Gaetano Gennaro Giada Giancarlo
    Gianmarco Giorgia Giuliano Giulio Giuseppina Graziella Ignazio Ilaria Immacolata Jacopo Luciana Luciano Luigia Maddalena Marcello Margherita Mariangela Massimiliano Mattia Maurizio Michela Mirella Nicoletta Nicolò Orazio
    Ottavia Pasquale Piera Pierluigi Raffaella Rocco Romina Rosanna Rosaria Silvano Tiziana Tiziano Tommaso Umberto Valerio Vincenza Viviana Vittoria Vittorio Adela Adolfo Adrián Agustín Ainhoa Aitana Aitor Alba Álvaro
    Andrés Ángel Ángela Araceli Asunción Begoña Belén Benito Borja Carlota Catalina Cayetano Concepción Consuelo Cristóbal Dolores Elías Emilio Encarnación Ernesto Esperanza Esteban Estefanía Eugenia Eugenio Eusebio Fermín
    Gerardo Gonzalo Gregorio Guadalupe Gustavo Héctor Hernán Hortensia Ignacio Inés Inmaculada Iñaki Iñigo Isidro Itziar Iván Jaime Jesús Jimena Joaquín Josefa Josefina Julián Julieta Lázaro Leandro Leonor Leticia Lourdes
    Lucía Lupe Macarena María Maribel Marisol Mariano Martín Matías Maximiliano Mercedes Milagros Minerva Mónica Montserrat Nerea Nieves Nuria Óscar Paloma Paz Pilar Ramiro Ramón Raquel Raúl Remedios Rocío Rodolfo Rogelio
    Rosario Rubén Salvador Saúl Sebastián Socorro Susana Tomás Vicente Víctor Ximena Yolanda Afonso Anabela Aníbal Antônio António Armando Augusto Baltazar Benedita Bernardo Caio Catarina Cátia Célia Cláudia Cláudio
    Conceição Débora Diogo Duarte Edite Eduarda Fabiana Fátima Fábio Filipa Filipe Flávia Gonçalo Graça Guilherme Helder Henrique Inês Iolanda Ivone Joaquim Júlia Júlio Letícia Lígia Lourenço Lúcia Luísa Luís Lurdes Mafalda
    Marcela Márcia Márcio Margarida Mário Matheus Natália Nélson Nuno Patrícia Raimundo Renato Rogério Rosângela Rúben Rui Sílvia Simão Soraia Tânia Tatiane Telma Thiago Vânia Vasco Virgínia Vítor Zulmira Aideen Arlo Bettie
    Brendan Bryony Cassandra Cassidy Cheryl Clarissa Cordelia Darcy Darnell Deirdre Deshawn Desmond Dexter Dorian Dwayne Elliot Elliott Eloise Elsie Esme Esmé Ethel Eunice Ezekiel Ezra Felicity Finlay Finley Gemma Georgina
    Gideon Giselle Godfrey Gwendolyn Hattie Hazel Hester Hettie Hollis Horatio Imogen Ignatius Isadora Isla Jarrod Jasper Jemima Jermaine Jethro Josiah Keisha Kendrick Lachlan Lakisha Latoya Lettie Lorraine Lucinda Lyndon
    Mabel Malcolm Maude Maureen Maxine Millicent Minnie Mortimer Nigel Octavia Odette Olive Ophelia Otis Percival Phineas Poppy Primrose Prudence Quincy Rafferty Reginald Rhonda Roderick Rosalind Rosamund Rowena Rufus
    Seraphina Shanice Shaniqua Sheldon Sherman Sybil Tabitha Tamika Tatum Theodora Theodore Thelma Trevor Trisha Tyrone Ulysses Vaughn Verity Violet Wallace Wendell Wilbur Wilfred Winifred Winston Xanthe Zachary Zara Zelda
    Alwine Antonius Arend Balthasar Berit Birger Broder Burghard Dankmar Detlev Dietlinde Dörte Eckehard Eike Eilert Ekkehard Engelbert Erdmute Ewald Fiete Focke Frauke Friedrun Gernot Gertraud Gesa Gesine Gotthilf Gottfried
    Gottlieb Gudula Gundula Hansjörg Heide Heidrun Heinke Herlinde Hermine Hilmar Hinnerk Hubertus Ilvy Irmtraud Isolde Jannes Janto Jelto Jörn Jost Karlheinz Klaas Korbinian Kunigunde Lieselotte Marret Mathis Mechthild
    Meinhard Mieke Momme Neele Okke Ortrud Ottilie Reimer Reinhild Rüdiger Ruprecht Telse Tilo Tjark Traudel Veit Wencke Wenke Wieland Zenzi
    Abigail Aiden Alana Alexei Alfie Alyssa Anett Anette Annie Archie Arlene Ashley Aubrey Ayden Ayse Ayşe Becky Bernice Beth Bethany Betty Billy Bjørn Bobby Bonnie Bradley Brent Brianna Bridget Brooke Bryan
    Caitlin Caleb Callum Cameron Candace Carrie Carson Cassie Charlie Chris Christy Cindy Clarence Clifford Cody Cole Colleen Colton Connie Corey Cory Courtney Curtis Daan Daphne Darlene Darrell Darren Dave
    Debbie Debra Delores Derrick Desiree Doug Dwight Easton Eddie Edna Egon Eleonore Elijah Ellie Ernest Evan Evie Ewan Faye Felicia Floyd Freddie Freja Freya Gail Gavin Genevieve Gertrude Gilbert Gladys Glenda
    Glenn Grayson Gunther Hailey Haley Hansi Harvey Henriette Herman Hilary Hinrich Inka Isaiah Jace Jackie Jacquelyn Janelle Jannis Jaxon Jayden Jen Jesse Jimmy Joann Jocelyn Jodi Jonah Jose Juanita Julika
    Justin Justus Kara Kari Katelyn Katrina Kayden Kayla Kaylee Kees Kelsey Kendra Kerry Kieran Kimberly Kristen Kristy Krystal Kylie Landon Lauren Lawrence Layla Leila Leroy Lester Levi Lewis Lieke Lillian Liz
    Lloyd Lori Lucille Mackenzie Maggie Maik Makayla Marcia Margie Margrit Marilyn Marita Markus Marsha Marvin Matt Meik Melvin Meredith Mette Micah Mikael Mikhail Mildred Millie Milton Mindy Mira Mitchell Molly
    Morris Nathaniel Nichole Nolan Noor Nour Ollie Paige Pamela Pete Phil Phyllis Preston Rachael Ray Reece Regine Resi Rob Rodney Rory Roxanne Russell Sadie Sally Scarlett Sepp Shane Shari Shawn Sheila Shelby
    Shelly Sherri Siegmar Skylar Stacey Stan Sybille Søren Tammy Tanya Tasha Taylor Terri Thore Tiffany Toby Tonya Tracey Traugott Travis Tyler Uschi Vernon Vicky Virgil Vroni Warren Wesley Whitney Willie Wyatt
    Xiao Zack Zane
    """.split(whereSeparator: \.isWhitespace).map { $0.lowercased() })
    /// Given names that are also everyday words; alone they need more proof.
    static let ambiguous: Set<String> = ["phil", "matt", "ray", "taylor", "stan", "jose", "levi", "cole", "travis", "zack", "carson", "mark", "will", "rose", "may", "april", "june", "august", "max", "grace", "hope", "faith", "joy", "art", "bill", "rich", "drew", "chase", "hunter", "mason", "carter", "dawn", "summer", "can", "per", "ole", "wolf", "falk", "till", "ernst", "frank", "christian", "roman", "florence", "virginia", "victoria", "georgia", "sydney", "paris", "jordan", "chance", "kay", "sue", "pat", "rob", "gene", "dean", "miles", "crystal", "ruby", "amber", "ivy", "iris", "viola", "flora", "hazel", "poppy", "violet", "jasper", "felicity", "verity", "primrose", "prudence", "mercedes", "santiago", "salvador", "lourdes", "hugo", "otis", "aurora", "stella", "nova", "alma", "else", "gloria", "isa", "ali", "bob", "norma", "linus", "jasmine", "maven", "gunda", "ava", "ada", "julia", "perl", "jade", "alexa", "java", "python", "go", "jay", "guy", "wolfram", "delta", "robin", "morgan", "clara", "sandy", "olive", "heather", "ginger", "daisy", "lily", "martin", "paul", "lore", "leo", "phoenix", "austin", "charlotte", "kim", "angelina"]
    /// Given names that are so often something else (colours, towns, "Bill To") that they only count in front of a surname no dictionary knows: "Ruby Obermoser", not "Ruby Depths".
    private static let seldomGiven: Set<String> = ["allen", "amber", "april", "austin", "bailey", "beverly", "bill", "brett", "carter", "chad", "chase", "chelsea", "cooper", "crystal", "dale", "dawn", "don", "earl", "ed", "ginger", "grace", "hagen", "harper", "hertha", "holly", "hunter", "jing", "jordan", "joy", "june", "lance", "lee", "lincoln", "logan", "madison", "mark", "mason", "mats", "ming", "misty", "myrtle", "parker", "pearl", "penny", "perry", "rose", "rosemary", "ruby", "savannah", "sherry", "spencer", "summer", "sydney", "troy", "wei", "will", "willow"]
    /// Those that are more often a word than a name. "Max" and "Clara" aren't: once the full name is known, they mean the person.
    static let words: Set<String> = ambiguous.subtracting(["max", "phil", "matt", "ray", "taylor", "stan", "jose", "levi", "cole", "travis", "zack", "carson", "falk", "ada", "robin", "morgan", "clara", "kim", "leo", "paul", "martin", "julia", "stella", "alma", "ali", "bob", "linus", "gunda", "ava", "alexa", "jay", "wolfram", "charlotte", "angelina", "kay", "christian", "frank", "isa", "ole", "iris", "viola", "jasmine", "victoria", "gloria", "jordan", "roman", "rob", "pat"])
    /// Capitalised words that name taggers keep mistaking for people or firms.
    static let notNames: Set<String> = labels.union(everyday)
    private static let labels: Set<String> = Set("ofc sgt lt capt insp cpl victim suspect narrative complainant officer incident offender defendant plaintiff kläger klägerin beklagter beklagte täter opfer verdächtiger room raum saal konferenzraum besprechungsraum meetingraum boardroom frau herr herrn hr fr fam familie jun sen hausverwaltung hausmeister gutachter gutachterin notar notarin architekt rechtsanwalt rechtsanwältin mitschüler mitschülerin protokollführer protokollführerin consultant mrs dob montag dienstag mittwoch donnerstag freitag samstag sonntag monday tuesday wednesday thursday friday saturday sunday januar februar märz april mai juni juli august september oktober november dezember january february march may june july october december hallo hi hey liebe lieber dear hello sehr geehrte geehrter grüße gruß regards best telefon tel fax email e-mail mobil datum betreff rechnung kunde kundin kunden kundennummer rechnungsnummer adresse name vorname nachname straße ort plz seite page deutschland germany österreich austria schweiz switzerland france frankreich usa uk europe europa english deutsch german the this that wir ich sie ihr ihre mein meine unser unsere bitte danke thanks please total summe betrag euro eur usd mwst ust iban bic swift gmbh ag kg json xml csv http https api url id uuid true false null none todo fixme note error warning info debug pdf word excel powerpoint office windows macos linux ios android iphone ipad mac google apple microsoft amazon facebook twitter instagram youtube linkedin github gitlab docker kubernetes python java javascript typescript swift rust node react angular vue sql mysql postgres postgresql sqlite redis mongodb chrome firefox safari slack zoom teams outlook whatsapp telegram discord bluetooth wifi wlan usb hdmi herr frau herrn mr mrs ms dr prof anlage anhang vertrag termin meeting montags version status beispiel test example sample lorem ipsum".split(separator: " ").map(String.init))
    /// Words that start headings and sentences. Some are also surnames, so after a given name they still count as one.
    private static let everyday: Set<String> = Set("""
    englisch englischkenntnisse deutsch französisch spanisch italienisch portugiesisch niederländisch dänisch schwedisch norwegisch finnisch polnisch tschechisch russisch ukrainisch türkisch arabisch persisch griechisch latein chinesisch japanisch koreanisch muttersprache
    french spanish italian portuguese dutch danish swedish norwegian finnish polish czech russian ukrainian turkish arabic greek latin chinese japanese korean native
    paypal klarna ebay netflix spotify dhl fedex visa mastercard revolut venmo zelle paydirekt giropay jira confluence sap trello asana notion figma photoshop illustrator indesign canva salesforce hubspot datev autocad solidworks matlab tableau informatik informatics
    license licence licensed licenses licences lizenz lizenzen software foundation package packages workbook worksheet keynote university institute anniversary experienced miss publisher section chapter appendix figure table navigation pane version copyright apache
    aktien anteile ausland inland fonds anleihen depot cell cells column columns row rows sheet sheets slide slides bullet bullets footnote footnotes endnote endnotes paragraph heading subtitle textbox zelle zellen spalte spalten zeile zeilen folie folien fußnote fußnoten kopfzeile fußzeile überschrift textfeld
        kundenbetreuung kundencenter privatkunden geschäftskunden firmenkunden personalabteilung personalwesen geschäftsleitung sales accounting billing rechnungswesen rechnungsstelle hotline customers human resources empfang versand
     ohne mit app willkommen welcome projekt project mit hof team firma company abteilung department vertrieb verkauf einkauf marketing kundendienst kundenservice service support buchhaltung personal geschäftsführung geschäftsführer geschäftsführerin leitung büro sekretariat verwaltung zentrale lager produktion technik entwicklung design finanzen controlling recht einführung überblick übersicht zusammenfassung inhalt inhaltsverzeichnis kapitel abschnitt tabelle abbildung bild anhang quelle quellen hinweis hinweise wichtig achtung stand
    angebot auftrag bestellung lieferung lieferschein gutschrift mahnung quittung beleg zahlung überweisung konto bank karte ausweis pass führerschein versicherung krankenkasse arzt ärztin patient patientin diagnose befund rezept medikament behandlung schule klasse lehrer lehrerin schüler schülerin eltern kind kinder mutter vater bruder schwester sohn tochter mann freund freundin nachbar nachbarin mieter mieterin vermieter vermieterin käufer verkäufer arbeitnehmer arbeitgeber auftraggeber auftragnehmer teilnehmer teilnehmerin ansprechpartner ansprechpartnerin bearbeiter bearbeiterin sachbearbeiter unterschrift zeuge zeugin
    anruf rückruf gespräch besprechung notiz notizen liste protokoll bericht antrag formular bescheid schreiben brief nachricht mitteilung einladung bestätigung kündigung bewerbung lebenslauf zeugnis arbeitsvertrag mietvertrag kaufvertrag wartungsvertrag rechnungen aufgabe aufgaben ergebnis ergebnisse frage fragen antwort antworten problem lösung ziel ziele plan woche monat jahr tag heute morgen gestern uhr zeit beginn ende dauer anzahl menge preis gesamt netto brutto steuer rabatt summe zwischen von für bei nach vor über unter aus zum zur und oder aber wenn dann auch noch nur alle alles kein keine nicht der die das den dem des ein eine einer eines einem im in am an auf es er wer was wo wie wann warum
    meeting notes attendees agenda minutes summary overview introduction contents chapter section table figure appendix source sources note important warning quote order delivery invoice receipt payment transfer account card passport insurance doctor patient diagnosis treatment school class teacher student parents child children mother father brother sister son daughter husband wife friend neighbour neighbor tenant landlord buyer seller employee employer client customer participant contact manager director signature witness call message letter report request form confirmation resume application contract task tasks result results question answer problem solution goal plan week month year day today tomorrow yesterday time start end amount price total subtotal tax discount between for from with and or but if then also only all no not a an it he she they we you who what where how when why is are was were be been has have had do does did can could should would will may might must please thank new old my your his her their our as at by in of on to up
    """.split(whereSeparator: \.isWhitespace).map(String.init)).subtracting(["may", "will"])

    static func isPlausible(_ s: String) -> Bool {
        let words = s.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        guard !words.isEmpty, words.count <= 6, !["iban", "bic"].contains(words[0]), s.contains(where: \.isLetter), !s.contains(where: { "{}[]<>=_|\\/".contains($0) }) else { return false }
        return !words.allSatisfy { notNames.contains($0) || $0.count < 2 }
    }

    static func isGiven(_ s: String) -> Bool { given.contains(s.lowercased()) }
    /// A word a dictionary knows, or one of the words that start headings.
    static func isEveryday(_ s: String) -> Bool {
        let w = s.lowercased(); return notNames.contains(w) || Words.contains(w)
    }
    private static let mailName = re("^\\s*\"?([^\"<>@]{2,60}?)\"?\\s*<[^<>@\\s]+@")
    /// "Ziva Quenfell <ziva@…>"
    static func beforeMail(_ s: String) -> [Span] {
        let ns = s as NSString; guard let m = mailName.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), couldBePerson(ns.substring(with: m.range(at: 1))) else { return [] }
        return [Span(range: trimmed(m.range(at: 1), in: ns), category: .person, source: .field, rank: 66)]
    }
    private static let particles: Set<String> = ["von", "van", "de", "der", "den", "zu", "zum", "zur", "di", "del", "della", "da", "dos", "la", "le", "al", "el", "bin", "ibn", "ten", "ter", "y", "und", "and", "&"]
    /// For a field that only says "name": "Anna Falk" and "Ziva Quenfell" are people, "Build and verify" and "MenuBarDemo" are not.
    /// - Parameter strict: in a program, one everyday word is enough to doubt it.
    static func couldBePerson(_ s: String, strict: Bool = false) -> Bool {
        let words = s.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        guard !words.isEmpty, words.count <= 5, isPlausible(s), !s.contains(where: \.isNumber), !words.contains(where: Doubts.isCamelCase) else { return false }
        // "a. Obermoser": an initial says nothing on its own.
        let own = words.filter { !particles.contains($0.lowercased()) && ($0.count > 1 || words.count == 1) }, hasInitial = words.contains { $0.count == 1 && !particles.contains($0.lowercased()) }, parts = own.flatMap { $0.split(separator: "-").map { $0.lowercased() } }
        let isLower = s == s.lowercased(), known = parts.contains { given.contains($0) && !ambiguous.contains($0) }
        if own.count == 1 { return hasInitial || known || parts.contains(where: ambiguous.contains) && !isLower }
        if isLower { return known && !own.contains { labels.contains($0) } }
        guard own.allSatisfy({ $0.first?.isUppercase == true }) else { return false }
        if known || parts.first.map(ambiguous.contains) == true { return own.last.map { !labels.contains($0.lowercased()) } ?? false }
        if strict { return own.count == 2 && seldomGiven.contains(own[0].lowercased()) && isRareSurname(own[1]) || own.allSatisfy { !isEveryday($0) } && !own.contains { Doubts.tools.contains($0.lowercased()) } }
        // "Wayland Tablet Protocol"
        if own.count > 2, own.dropFirst().allSatisfy(isEveryday) { return false }
        // "Xiulan Stone": a first word that no dictionary knows.
        return !isEveryday(own[0]) || own.count == 2 && !isEveryday(own[1]) && !notNames.contains(own[0].lowercased()) && own[1].count > 3
    }

    private static let leadingTitles = re("(?:(?:i\\.\\s?[AV]|ppa|Ofc|Sgt|Lt|Capt|Det|Insp|Cpl|Rev|Hon|Prof|Dr|Dipl|Ing|med|phil|rer|nat|jur|h\\.\\s?c|Mag)(?:\\.-?|\\b)\\s*)+(?=\\p{Lu})")
    /// "Bitte Henrike Falk" starts with a word that isn't a name.
    static func strippedStart(_ r: NSRange, in ns: NSString) -> NSRange {
        var r = r
        // "Dr. med. Jaro Falk": titles stay.
        if let t = leadingTitles.firstMatch(in: ns as String, options: .anchored, range: r), t.range.length > 0, t.range.length < r.length { r = NSRange(location: r.location + t.range.length, length: r.length - t.range.length) }
        while true { let s = ns.substring(with: r); guard let gap = s.rangeOfCharacter(from: .whitespacesAndNewlines), notNames.contains(s[..<gap.lowerBound].lowercased().trimmingCharacters(in: .punctuationCharacters)), s[gap.upperBound...].contains(where: \.isUppercase) else { return r }; let n = (String(s[..<gap.upperBound]) as NSString).length; r = NSRange(location: r.location + n, length: r.length - n) }
    }

    /// "Obermoser", not "Jonas" ("Will Jonas come?"), "Kubernetes" or "CSV".
    private static func isRareSurname(_ s: String) -> Bool { guard let w = s.split(separator: " ").last, w.count > 3, w.dropFirst().contains(where: \.isLowercase) else { return false }; return !isGiven(String(w)) && !isEveryday(String(w)) && !Doubts.tools.contains(w.lowercased()) && !Doubts.isCamelCase(String(w)) }
    private static let givenAndSurname = re("(?<![\\p{L}\\d-])(\\p{Lu}[\\p{L}]+(?:-\\p{Lu}[\\p{L}]+)?)((?:[^\\S\\n]\\p{Lu}\\.)?(?:[^\\S\\n](?:von|van|de|der|zu|di|del|la|da|dos|el|al))*[^\\S\\n]\\p{Lu}[\\p{L}'’]+(?:-\\p{Lu}[\\p{L}'’]+)*)?(?![\\p{L}\\d])")
    private static let inverted = re("(?<![\\p{L}\\d-])\\p{Lu}[\\p{L}'’]+(?:-\\p{Lu}[\\p{L}'’]+)*,\\s(\\p{Lu}[\\p{L}]+)(?:\\s\\p{Lu}[\\p{L}.]*)?(?![\\p{L}\\d-])")

    /// Names given away by their surroundings or by a known given name.
    static func find(in text: String, role: TextUnit.Role) -> [Span] {
        let ns = text as NSString, whole = NSRange(location: 0, length: ns.length); var out: [Span] = []
        for r in rules {
            r.regex.enumerateMatches(in: text, range: whole) { m, _, _ in
                guard let m else { return }; let range = m.range(at: r.group); guard range.location != NSNotFound, range.length > 1 else { return }
                let s = ns.substring(with: range); guard isPlausible(s) else { return }
                let own = r.category == .person ? strippedStart(trimmed(range, in: ns), in: ns) : firm(trimmed(range, in: ns), in: ns)
                // "Die GmbH" names nobody.
                if r.category == .organization, isOnlyForm(ns.substring(with: own)) { return }
                out.append(Span(range: own, category: r.category, source: .name, rank: r.rank))
            }
        }
        for r in careful { r.enumerateMatches(in: text, range: whole) { m, _, _ in
            guard let m, case let w = ns.substring(with: m.range(at: 1)), isPlausible(w), isGiven(w) || w.contains(" ") && !w.contains(",") && couldBePerson(w) || w.components(separatedBy: ", ").allSatisfy({ !isEveryday($0) }) && !Doubts.tools.contains(w.lowercased()) else { return }
            out.append(Span(range: m.range(at: 1), category: .person, source: .name, rank: 57))
        } }
        quotedFirm.enumerateMatches(in: text, range: whole) { m, _, _ in if let m { out.append(Span(range: m.range(at: 1), category: .organization, source: .name, rank: 60)) } }
        // "Rechnung Jörg Weidner": a word that isn't a given name doesn't use up the next one.
        var from = 0
        while let m = givenAndSurname.firstMatch(in: text, options: .withTransparentBounds, range: NSRange(location: from, length: ns.length - from)) {
            from = NSMaxRange(m.range(at: 1)); let first = ns.substring(with: m.range(at: 1)).lowercased()
            let parts = first.split(separator: "-").map(String.init)
            let tail = m.range(at: 2)
            // In a cell it ranks lowest: "Rose Quarz" in a column of products stays.
            let isSeldom = !parts.contains(where: given.contains); if isSeldom { guard seldomGiven.contains(first), tail.location != NSNotFound, isRareSurname(ns.substring(with: tail)) else { continue } }
            if tail.location != NSNotFound {
                let surname = ns.substring(with: tail).trimmingCharacters(in: .whitespaces)
                let last = surname.split(separator: " ").last.map { $0.lowercased() } ?? ""
                // "M4 Max Chip": the first word is a name only if the second could be one.
                let isThing = ambiguous.contains(first) && (notNames.contains(last) || Doubts.tools.contains(last))
                if firmWords.contains(last) {
                    var end = NSMaxRange(m.range); while let more = nextWord.firstMatch(in: text, options: .anchored, range: NSRange(location: end, length: ns.length - end)), firmWords.contains(ns.substring(with: more.range(at: 1)).lowercased()) { end = NSMaxRange(more.range) }
                    out.append(Span(range: NSRange(location: m.range.location, length: end - m.range.location), category: .organization, source: .name, rank: 50)); from = end; continue
                }
                // "Felix Falk's"
                var whole = m.range; if surname.hasSuffix("'s") || surname.hasSuffix("’s") { whole.length -= 2 }
                if !labels.contains(last), !isThing, !(ambiguous.contains(first) && role != .value && tail.length < 4) {
                    out.append(Span(range: whole, category: .person, source: .name, isUnsure: ambiguous.contains(first) || isSeldom, rank: isSeldom && role == .value ? 41 : 58)); from = NSMaxRange(m.range); continue
                }
            }
            guard !ambiguous.contains(first), first.count > 2, !ns.substring(from: NSMaxRange(m.range(at: 1))).hasPrefix(" freundlich") else { continue }    // "Vit freundlichen Grüßen" is a misread "Mit"
            out.append(Span(range: m.range(at: 1), category: .person, source: .name, rank: 52))
        }
        inverted.enumerateMatches(in: text, range: whole) { m, _, _ in
            guard let m, given.contains(ns.substring(with: m.range(at: 1)).lowercased()), isPlausible(ns.substring(with: m.range)), case let front = ns.substring(with: m.range).prefix(while: { $0 != "," }).lowercased(), !notNames.contains(front), !given.contains(front) || ambiguous.contains(front) || ns.substring(with: m.range).hasSuffix(".") else { return }
            // "5 Personen, Max: 40"
            if ambiguous.contains(ns.substring(with: m.range(at: 1)).lowercased()), isEveryday(front) { return }
            // "Max, Lena and Tom"
            if given.contains(front), ns.substring(from: NSMaxRange(m.range)).range(of: "^(?:,| and | und | & | or | oder )", options: .regularExpression) != nil { return }
            // "Henrike Falk, Tobias Berg" is a list of two people.
            let before = ns.substring(to: m.range.location).suffix(40).split(whereSeparator: { $0.isWhitespace && !$0.isNewline }).last; if m.range.location > 0, ns.character(at: m.range.location - 1) == 32, before?.first?.isUppercase == true, before?.last?.isLetter == true { return }
            out.append(Span(range: m.range, category: .person, source: .name, rank: 59))
        }
        // "live/jonas" and `jonas`
        if role != .code, text.contains("/") || text.contains("`") { smallName.enumerateMatches(in: text, range: whole) { m, _, _ in
            guard let m else { return }; let w = ns.substring(with: m.range(at: 1)); guard given.contains(w), !ambiguous.contains(w), !Doubts.tools.contains(w) else { return }
            out.append(Span(range: m.range(at: 1), category: .person, source: .name, rank: 51))
        } }
        out += besideMails(text)
        // "Emre und Finja": who stands next to a person is one, too.
        for s in out where s.category == .person && s.rank >= 52 && s.rank != 69 {
            let end = NSMaxRange(s.range), near = [pairAfter.firstMatch(in: text, options: [.anchored, .withTransparentBounds], range: NSRange(location: end, length: min(60, ns.length - end))), pairBefore.firstMatch(in: text, options: .withTransparentBounds, range: NSRange(location: max(0, s.range.location - 60), length: min(60, s.range.location)))]
            for m in near { guard let m, case let w = ns.substring(with: m.range(at: 1)), isPlausible(w), isGiven(w) || !isEveryday(w) && !Doubts.tools.contains(w.lowercased()) else { continue }; out.append(Span(range: m.range(at: 1), category: .person, source: .name, isUnsure: !isGiven(w), rank: 55)) }
        }
        // 'Ada Lovelace' in single quotes: the closing one isn't hers.
        for i in out.indices { while out[i].range.length > 1, [0x27, 0x2019].contains(ns.character(at: NSMaxRange(out[i].range) - 1)) { out[i].range.length -= 1 } }
        return out
    }

    private static let pairAfter = re("(?:[ ](?:und|and|&|oder|or)[ ]|[ ]?/[ ]?)(\(word))(?![\\p{L}\\d-])"), pairBefore = re("(?<![\\p{L}\\d-])(\(word))(?:[ ](?:und|and|&|oder|or)[ ]|[ ]?/[ ]?)$")
    private static let mailOwner = re("(?<![\\p{L}\\d])(\\p{Lu}[\\p{L}'’.-]+(?:[ ]\\p{Lu}[\\p{L}'’.-]*){1,3})[\"']?[ ]?<[^<>@\\s]+@[^<>\\s]+>")
    /// "could not deliver to Anneke Lund <anneke@…>", also in logs and programs
    static func besideMails(_ text: String) -> [Span] {
        guard text.contains("@") else { return [] }; let ns = text as NSString; var out: [Span] = []
        mailOwner.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, case let r = strippedStart(m.range(at: 1), in: ns), couldBePerson(ns.substring(with: r)) else { return }; out.append(Span(range: r, category: .person, source: .name, rank: 66))
        }
        return out
    }
    private static let addressWords: Set<String> = ["alte", "alter", "altes", "neue", "neuer", "neues", "große", "großer", "kleine", "kleiner", "obere", "oberer", "untere", "unterer", "hohe", "hoher", "lange", "langer", "breite", "breiter", "kurze", "kurzer", "am", "an", "im", "in", "auf", "zum", "zur", "unter", "hinter", "vor", "der", "den", "dem", "die", "das", "st", "sankt"]
    private static let streetEnds: Set<String> = ["straße", "strasse", "str", "weg", "allee", "platz", "gasse", "damm", "ufer", "ring", "berg", "hof", "markt", "wall", "graben", "garten", "feld", "kamp", "steig", "pfad", "promenade", "chaussee"]
    /// "Eigentümerversammlung WEG Lerchenweg 12": the street starts at the last word, or one before "Str."
    static func street(_ r: NSRange, in ns: NSString) -> NSRange {
        var r = r
        while true {
            let s = ns.substring(with: r), head = String(s.prefix { !$0.isNumber }), words = head.split(whereSeparator: { $0 == " " || $0 == "-" }); guard words.count > 1, let last = words.last, let gap = head.firstIndex(where: { $0 == " " }) else { return r }
            let isBare = streetEnds.contains(last.lowercased().trimmingCharacters(in: .punctuationCharacters)); guard words.count > (isBare ? 2 : 1) else { return r }
            let w = String(head[..<gap]), low = w.lowercased(); guard !addressWords.contains(low), notNames.contains(low) || isEveryday(low) || !isBare && ["ung", "schaft", "heit", "keit", "tion", "liste", "protokoll"].contains(where: low.hasSuffix) || w.count > 1 && w == w.uppercased() else { return r }
            let n = (String(s[...gap]) as NSString).length; r = NSRange(location: r.location + n, length: r.length - n)
        }
    }

    private static let nextWord = re("[ ](\\p{Lu}\\p{Ll}+)(?![\\p{L}\\d-])")
    /// "Hollis Property Group" is a company, although Hollis is a first name.
    private static let firmWords: Set<String> = ["group", "gruppe", "holding", "holdings", "property", "properties", "realty", "partners", "systems", "solutions", "consulting", "studios", "industries", "insurance", "media", "labs", "ventures", "capital", "logistics", "technologies", "technology", "services", "bank", "hotels", "foods", "motors", "pharma", "energy", "immobilien", "logistik", "technik", "bau", "elektro", "sanitär", "hospital", "clinic", "college", "university", "school", "street", "avenue", "road", "museum", "airport", "stadium"]
    private static let beforeFirms = "Between|With|From|By|For|To|At|And|The|Our|Your|Dear|Company|Client|Customer|Supplier|Contractor|Zwischen|Mit|Bei|Für|An|Und|Die|Der|Das|Dem|Den|Eine?|Unsere?|Ihre?|Firma|Kunde|Kundin|Lieferant|Auftraggeber(?:in)?|Auftragnehmer(?:in)?"
    private static let firmStart = re("^(?:(?:19|20)\\d\\d(?:\\s?[-–,]\\s?(?:19|20)\\d\\d)*,?\\s+(?=\\p{Lu})|(?:(?:\(beforeFirms))\\s+(?:(?:the|our|your|der|die|dem|den|das|und|and)\\s+)*(?=[\\p{Lu}\\d]))+)")
    /// "… Herrn Falk. Die GmbH": a new sentence. "Philippine L. Dist. Telephone Co." is one name.
    private static let sentenceEnd = re("^.*\\p{L}{4,}\\.\\s+(?=(?:\(beforeFirms))\\s)")
    private static let firmEnd = re("[\\s.,]+[Aa]ll [Rr]ights.*$")
    private static func isOnlyForm(_ s: String) -> Bool { Detector.legalForm.firstMatch(in: " " + s, range: NSRange(location: 0, length: (s as NSString).length + 1))?.range.location == 0 }
    /// "2013 Elgato Systems GmbH" and "Yuta Mori All Rights Reserved" in a copyright line, "Between Brightfen Roofing LLC" in a contract.
    private static func firm(_ r: NSRange, in ns: NSString) -> NSRange {
        let s = ns.substring(with: r), n = (s as NSString).length, cut = sentenceEnd.firstMatch(in: s, range: NSRange(location: 0, length: n))?.range.length ?? 0, a = cut + (firmStart.firstMatch(in: s, range: NSRange(location: cut, length: n - cut))?.range.length ?? 0), b = firmEnd.firstMatch(in: s, range: NSRange(location: a, length: n - a))?.range.location ?? n
        return b - a > 1 ? NSRange(location: r.location + a, length: b - a) : r
    }

    private static let smallName = re("(?<=[\\p{L}\\d_-]/|`)(\\p{Ll}{5,})(?=[/`\\s,;)]|[.]?$)")
    private static let twoWords = re("^(\\p{Lu}\\p{Ll}{2,})[ ](?:(?:von|van|de|der|zu|\\p{Lu}\\.)[ ])?((?:[OD][’']|Mc|Mac|Fitz)?\\p{Lu}[\\p{Ll}’']{2,}(?:-\\p{Lu}\\p{Ll}+)?)$")
    /// "Ziva Quenfell" alone in a cell, a tab or a file name: two words that no dictionary knows.
    static func rare(_ text: String) -> [Span] {
        let ns = text as NSString; guard ns.length < 50, let m = twoWords.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return [] }
        for g in 1...2 { let w = ns.substring(with: m.range(at: g)).lowercased(); if isEveryday(w) { return [] } }
        return [Span(range: m.range, category: .person, source: .name, isUnsure: true, rank: 45)]
    }

    /// "Lebenslauf Ziva Quenfell 2026.pdf": what is left when the everyday words around it are taken away.
    static func rare(inFileName text: String) -> [Span] {
        let whole = rare(text); if !whole.isEmpty { return whole }; let ns = text as NSString; guard ns.length < 120 else { return [] }
        var words = ns.pathExtension.count < 6 ? ns.deletingPathExtension.split(separator: " ")[...] : text.split(separator: " ")[...]; let all = words.count
        func says(_ w: Substring) -> Bool { w.count > 2 && !w.contains(where: { $0.isNumber || $0.isPunctuation }) && !isEveryday(w.lowercased()) }
        while let w = words.first, !says(w) { words.removeFirst() }; while let w = words.last, !says(w) { words.removeLast() }
        guard words.count == 2, all > 2, let a = words.first, let b = words.last, let m = rare("\(a) \(b)").first else { return [] }; let r = ns.range(of: "\(a) \(b)"); guard r.length == m.range.length else { return [] }
        return [Span(range: r, category: .person, source: .name, isUnsure: true, rank: 45)]
    }

    /// Comments and quoted text of a line of program code.
    static func texts(inCode text: String) -> [(range: NSRange, isComment: Bool)] {
        let ns = text as NSString; var out: [(NSRange, Bool)] = []; guard ns.length < 5000 else { return [] }
        codeText.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, let g = (1...4).first(where: { m.range(at: $0).location != NSNotFound }) else { return }; let r = m.range(at: g); if r.length > 3 { out.append((r, g > 2)) }
        }
        return out
    }
    /// Names in program code: only in comments and quoted text, never in the code itself.
    static func inCode(_ text: String) -> [Span] {
        let ns = text as NSString; return texts(inCode: text).flatMap { r, _ in find(in: ns.substring(with: r), role: .value).filter { $0.category == .person || $0.rank >= 58 }.map { var s = $0; s.range.location += r.location; return s } }
    }
    /// "// call 0151 23456789, Lindenweg 4": what people write to each other in a program.
    static func notesInCode(_ text: String) -> [Span] {
        guard text.contains(where: \.isNumber) || text.contains(".") else { return [] }; let ns = text as NSString
        return texts(inCode: text).flatMap { r, isComment -> [Span] in
            guard isComment || r.length < 200 else { return [] }; let t = ns.substring(with: r)
            return Patterns.find(in: t, role: .value).filter { [.phone, .address, .birthDate, .link, .place].contains($0.category) && (isComment || $0.category != .link || $0.rank > 38) }.map { var s = $0; s.range.location += r.location; return s }
        }
    }
    private static let codeText = re("\"((?:[^\"\\\\]|\\\\.)*)\"|'((?:[^'\\\\]|\\\\.)*)'|(?:^|\\s)(?://|#|--|;|REM )(.*)$|^\\s*(?:/?\\*\\*?|<!--)(.*)$")

    private static let surname = re("[^\\S\\n](\\p{Lu}[\\p{Ll}'’]{2,}(?:-\\p{Lu}[\\p{L}'’]+)*)(?![\\p{L}\\d])")

    /// Apple's own name recognition. Good in English, over-eager in German, so it only adds what looks like a name.
    static func tagged(in text: String) -> [Span] {
        let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass]); tagger.string = text; var out: [Span] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, r in
            guard let tag, [.personalName, .organizationName, .placeName].contains(tag) else { return true }
            let s = String(text[r]); guard isPlausible(s), s.first?.isUppercase == true, s.count > 2 else { return true }
            if tag != .personalName, r.lowerBound > text.startIndex {
                // "im Hof", "am Markt": towns and firms have no article in German.
                let before = text[..<r.lowerBound].suffix(8).split(whereSeparator: \.isWhitespace).last.map { $0.lowercased() } ?? ""; if ["im", "am", "dem", "den", "zum", "zur", "vom", "beim", "ins", "ans", "ein", "eine", "einen", "einem", "einer"].contains(before) { return true }
            }
            let confidence = tagger.tagHypotheses(at: r.lowerBound, unit: .word, scheme: .nameType, maximumCount: 1).0[tag.rawValue] ?? 0.5
            var category: Category = tag == .personalName ? .person : tag == .organizationName ? .organization : .place
            guard confidence > (category == .person ? 0.55 : 0.7) else { return true }
            var range = NSRange(r, in: text)
            // "for Ziva Quenfell.": an unusual surname is often left out. A word no dictionary knows belongs to the name.
            if category != .organization, !s.contains(" "), let m = surname.firstMatch(in: text, options: .anchored, range: NSRange(location: NSMaxRange(range), length: (text as NSString).length - NSMaxRange(range))) {
                let w = (text as NSString).substring(with: m.range(at: 1)).lowercased()
                if !notNames.contains(w), !Words.contains(w) { range.length += m.range.length; category = .person }
            }
            // "Leandros Mitschüler Emre" are two people and a word.
            let words = s.components(separatedBy: " "); if category == .person, words.count > 2, let odd = words.indices.dropFirst().dropLast().first(where: { isEveryday(words[$0]) && !isGiven(words[$0]) && words[$0].first?.isUppercase == true }) {
                let ns = text as NSString
                for part in [words[..<odd].joined(separator: " "), words[(odd + 1)...].joined(separator: " ")] { let r = ns.range(of: part, range: range); if r.location != NSNotFound { out.append(Span(range: r, category: .person, source: .name, isUnsure: confidence < 0.85, rank: 46)) } }
                return true
            }
            out.append(Span(range: category == .person ? strippedStart(range, in: text as NSString) : range, category: category, source: .name, isUnsure: confidence < 0.85 || !s.contains(" ") && s == s.uppercased(), rank: category == .person ? 46 : 42))
            return true
        }
        return out
    }

    private static let honorifics: Set<String> = ["frau", "herr", "herrn", "dr", "prof", "mr", "mrs", "ms", "an", "firma"]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    /// Addresses and phone numbers as Mail and Safari would underline them.
    static func detected(in text: String) -> [Span] {
        let ns = text as NSString; var out: [Span] = []
        detector?.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }; let s = ns.substring(with: m.range)
            if m.resultType == .address {
                let parts = m.addressComponents ?? [:]
                guard parts[.street] != nil || parts[.zip] != nil && parts[.city] != nil, s.contains(where: \.isNumber) else { return }
                // Two addresses in a row, the number of the bill above or "Frau", "Dr. Clara Lindemann" also end up in it: look at every line.
                var lines: [NSRange] = [], at = m.range.location
                while at < NSMaxRange(m.range) { let l = NSIntersectionRange(ns.lineRange(for: NSRange(location: at, length: 0)), m.range); lines.append(l); at = max(NSMaxRange(l), at + 1) }
                let last = lines.lastIndex { ns.substring(with: $0).contains(where: \.isNumber) } ?? 0; var run: NSRange?, hasStreet = false
                func close() { if let r = run.map({ trimmed($0, in: ns) }), r.length > 3 { out.append(Span(range: r, category: .address, source: .pattern, rank: 57)) }; run = nil }
                for (i, l) in lines.enumerated() {
                    let line = ns.substring(with: l), words = line.lowercased().split { !$0.isLetter }.map(String.init), hasNumber = line.contains(where: \.isNumber)
                    if lines.count > 1, words.isEmpty, i == 0 || !hasNumber { close(); continue }
                    if !hasNumber, i < last {
                        if words.allSatisfy({ honorifics.contains($0) }) { close(); continue }
                        let r = strippedStart(trimmed(l, in: ns), in: ns), t = ns.substring(with: r)
                        if !hasStreet || honorifics.contains(words[0]), t.range(of: "^\\p{Lu}[\\p{L}'’.-]+(?: \\p{Lu}[\\p{L}'’.-]*){1,3}$", options: .regularExpression) != nil, isPlausible(t), !t.split(separator: " ").contains(where: { notNames.contains($0.lowercased()) }) { close(); out.append(Span(range: r, category: .person, source: .pattern, rank: 56)); continue }
                    }
                    if hasNumber { hasStreet = true }; run = run.map { NSUnionRange($0, l) } ?? l
                }
                close()
            } else if s.first == "+" || s.first == "0" || s.first == "(" || s.split(whereSeparator: { !$0.isNumber }).count <= 4, s.filter(\.isNumber).count >= 7, Set(s.filter(\.isNumber)).count > 2, !Patterns.looksLikeDate(s), s.contains(where: { " -/()+.".contains($0) }), !s.contains(",") {
                let before = m.range.location > 0 ? ns.substring(with: NSRange(location: m.range.location - 1, length: 1)) : " "
                guard before.rangeOfCharacter(from: .alphanumerics) == nil, before != "-", before != "." else { return }
                out.append(Span(range: trimmed(m.range, in: ns), category: .phone, source: .pattern, isUnsure: true, rank: 41))
            }
        }
        return out
    }

    static func trimmed(_ r: NSRange, in s: NSString) -> NSRange {
        var r = r; let set = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:"))
        while r.length > 0, let u = UnicodeScalar(s.character(at: r.location)), set.contains(u) { r.location += 1; r.length -= 1 }
        while r.length > 0, let u = UnicodeScalar(s.character(at: r.location + r.length - 1)), set.contains(u) { r.length -= 1 }
        return r
    }
}
