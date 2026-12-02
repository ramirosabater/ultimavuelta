-- =====================================================================
-- Última Vuelta · Mesas fijas y flexibles
--   · Fija: está siempre. Flexible: se habilita las noches que se usa (las de afuera en verano,
--     las de un evento) y se guarda cuando no. Guardada no aparece en Mesas y su QR no anda,
--     pero conserva el número y el QR: al habilitarla, el QR impreso vuelve a andar.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

alter table mesas add column if not exists flexible boolean not null default false;
