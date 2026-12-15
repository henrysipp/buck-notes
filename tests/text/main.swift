import NoteText

precondition(wordCount(of: "") == 0)
precondition(wordCount(of: "oat-milk, coffee") == 3)
precondition(wordCount(of: "naïve café ☕️") == 2)
precondition(title(of: "") == nil)
precondition(title(of: " \n\t\n") == nil)
precondition(title(of: "\n  Trip idéas \nLisbon") == "Trip idéas")
print("PASS Swift calls Rust for titles and word counts")
