import { SubNav } from '../../components/Layout'
import { useAuth } from '../../auth/AuthProvider'

export function SubNavAdmin() {
  const { perfil } = useAuth()
  const items: [string, string][] = [['/admin/clientes', 'Clientes'], ['/admin/proveedores', 'Proveedores'], ['/admin/gastos', 'Gastos'], ['/admin/cuentas', 'Cuentas'], ['/admin/facturas', 'Facturas']]
  if (perfil?.rol === 'admin') items.push(['/admin/usuarios', 'Usuarios'], ['/admin/facturacion', 'Facturación'], ['/admin/configuracion', 'Configuración'], ['/admin/registro', 'Registro'])
  return <SubNav items={items} />
}
