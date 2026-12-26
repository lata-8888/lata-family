-- Bring-Kacheln: Bild je Produkt (Emoji oder auf 96x96 verkleinertes Foto als data-URL, höchstens 24000 Zeichen).
-- Ändern darf es, wer das Produkt umbenennen darf (Ersteller/in, Admins; Policy products_update).
alter table public."lata-products" add column if not exists img text check (img is null or char_length(img) <= 24000);
