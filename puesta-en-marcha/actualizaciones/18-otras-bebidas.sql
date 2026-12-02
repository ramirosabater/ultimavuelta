-- =====================================================================
-- Última Vuelta · "Vinos" pasa a llamarse "Otras bebidas con alcohol"
--   (ahí van los vinos, el whisky y cualquier otra bebida con alcohol que no sea trago ni cerveza)
--   Lo vendido antes también pasa al nombre nuevo, para que los tableros lo muestren junto.
--
--   Si la base ya está andando, este archivo se pega solo en el SQL Editor.
--   Se puede pegar más de una vez.
-- =====================================================================

update categorias set nombre = 'Otras bebidas con alcohol'
where nombre = 'Vinos' and not exists (select 1 from categorias where nombre = 'Otras bebidas con alcohol');
update ticket_items set categoria = 'Otras bebidas con alcohol' where categoria = 'Vinos';
