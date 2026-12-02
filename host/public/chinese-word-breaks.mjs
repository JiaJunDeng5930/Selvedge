const chineseWords = new Intl.Segmenter('zh', { granularity: 'word' });

export function chineseWordBreaks(document, text, protectedPhrases) {
  if (!/\p{Script=Han}/u.test(text)) return [];
  const parts = protectedPhrases ? text.split(protectedPhrases) : [text];
  const words = parts.flatMap((part, index) =>
    index % 2 ? [part] : Array.from(chineseWords.segment(part), entry => entry.segment));
  if (words.length < 2) return [];
  const nodes = [];
  for (const word of words) {
    if (nodes.length) nodes.push(document.createElement('wbr'));
    nodes.push(document.createTextNode(word));
  }
  return nodes;
}
