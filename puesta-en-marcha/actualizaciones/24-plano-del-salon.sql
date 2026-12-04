-- =====================================================================
-- Última Vuelta · Plano del salón
--   Dónde está cada mesa en el dibujo del local (pantalla Mesas → Plano) y su forma.
--   plano_x / plano_y: posición en el dibujo (0 a 100 de ancho, 0 a 64 de alto). Sin posición, la app
--   la ubica sola en un lugar de arranque hasta que alguien la acomoda.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor (una vez; se puede volver a pegar).
-- =====================================================================

alter table mesas add column if not exists plano_x numeric(5,2);
alter table mesas add column if not exists plano_y numeric(5,2);
alter table mesas add column if not exists forma text not null default 'cuadrada';
do $$ begin
  alter table mesas add constraint mesas_forma check (forma in ('cuadrada', 'larga', 'redonda', 'box'));
exception when duplicate_object then null; end $$;
