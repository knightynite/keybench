# Corpus sources

Everything in this directory is public domain or written for this project. No shipped
data carries a third-party licence restriction, so the word lists can be redistributed
under the same MIT terms as the rest of the project.

## english-1k.txt, english-10k.txt

Word frequency lists built from 36 public domain works available through Project
Gutenberg, all first published before 1929 and in the public domain in the United States:

- A Doll's House
- A Tale of Two Cities
- Adventures of Huckleberry Finn
- Alice's Adventures in Wonderland
- Anthem
- Don Quixote
- Dracula
- Dubliners
- Emma
- Frankenstein
- Great Expectations
- Grimms' Fairy Tales
- Heart of Darkness
- Jane Eyre
- Leviathan
- Metamorphosis
- Middlemarch
- Moby-Dick
- Peter Pan
- Pride and Prejudice
- Sense and Sensibility
- Songs of Innocence and of Experience
- The Adventures of Sherlock Holmes
- The Adventures of Tom Sawyer
- The Iliad
- The Odyssey
- The Picture of Dorian Gray
- The Prince
- The Republic
- The Scarlet Letter
- The Turn of the Screw
- Treasure Island
- Ulysses
- Walden
- War and Peace
- Wuthering Heights

**Method.** Gutenberg boilerplate stripped, text lowercased, tokenised to runs of a-z,
counted, ordered by frequency. Kept words of 2 to 9 characters, plus "a" and "i". A short
list of archaic forms (thou, thee, hath, doth and similar) was removed, since the point
is words worth practising rather than the vocabulary of one century.

**Proper nouns are filtered by document frequency rather than by a name list.** A
character or place name is frequent inside one book and absent from every other, so
requiring a word to appear across several independent works removes it automatically.
The narrow list requires a word in most of the corpus; the wider list requires it in
several books, trading a little strictness for vocabulary. This is what keeps
"queequeg", "darcy" and "holmes" out of a list meant for typing practice.

Only sources that could be identified by title are included, so every word shipped here
traces back to a named public domain work.

Project Gutenberg's trademark terms cover their editions. A word frequency count derived
from public domain text is not one of their editions, and no Gutenberg boilerplate is
reproduced here.

## quotes.json

Public domain literature and public domain documents only.

## code-swift.txt, code-python.txt, code-js.txt

Written for this project.
