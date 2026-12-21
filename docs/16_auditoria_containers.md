# Auditoría de `containers/`

Revisión de buenas prácticas y errores de los contenedores, con ASan, UBSan y ThreadSanitizer sobre todos los demos. Cada punto indica qué se encontró, qué se cambió y qué queda como límite conocido.

## Corregido

| # | Problema | Cambio |
|---|---|---|
| 1 | Una función pasada a `call`, `rcall` o `FirstThat` que usaba el mismo contenedor (`v.size()`, `v.push_back()`) se bloqueaba para siempre. | `LockableOp` usa `std::recursive_mutex` (`core/traversalops.h`). La función ya puede consultar el contenedor. No debe agregar o quitar elementos mientras recorre: los iteradores quedarían inválidos. |
| 2 | `Vector::rbegin()` y `rend()` sumaban un desplazamiento a `nullptr` en un vector vacío (comportamiento indefinido, UBSan lo marcaba). | Si `m_size == 0` devuelven `nullptr` en ambos (`lists/vector.h`). |
| 3 | `Vector::at` y `operator[]` devuelven una referencia sin tomar el mutex. | No se puede proteger una referencia devuelta. Queda documentado en el comentario de `at`: es inválida si otro hilo agrega elementos. |
| 4 | La pestaña HashTable de la TUI decía "tabla hash, O(1) promedio", pero el contenedor es un mapa ordenado sobre un AVL (O(log n)). | Texto de la TUI corregido. El contenedor no cambia. |
| 5 | `Vector` copiaba al crecer y `pop_back` dejaba el elemento quitado en memoria. | `resize` mueve (`std::move`) y `pop_back` reemplaza el nodo quitado por uno vacío. |
| 6 | La pestaña MerkleTree no avisaba que su hash no es criptográfico. | La descripción lo aclara. Para uso real está `BitcoinMerkleHasher` (SHA-256). |
| 7 | Solo había demos, sin una forma de correrlos como prueba. | `make test` ejecuta `./main`; una comprobación fallida termina el programa con error. `DemoRegresiones` (`./main regresiones`) cubre los puntos 1, 2 y 5. |
| 8 | El Makefile no vigilaba los `.h` fuera de dos niveles y compilaba sin avisos. | Los encabezados se buscan con `find`, se agregó `-Wall -Wextra` y se inicializó `Box` en `visualization.h`, que era el único aviso. |
| 9 | `~Vector` era `virtual` sin que nadie heredara de `Vector`. | Se quitó `virtual`. |

## Límites conocidos (no cambiados)

- **`const_cast` en `HashTable::EntryIterator::operator*`:** devuelve el valor modificable también desde un iterador constante. La tabla lo evita con `Value` o `const Value` según el tipo de iterador, pero el cast lo oculta al compilador.
- **`BinaryTree` sin balanceo:** `height`, `destroy` y `clone` son recursivos. Con claves insertadas en orden y cientos de miles de nodos la profundidad es n y la pila puede agotarse. El AVL y el BTree no tienen este problema.
- **`Vector::at`, `operator[]` e iteradores:** no son seguros si otro hilo escribe a la vez (punto 3).

## Cómo se verificó

```
make test
g++ -std=c++23 -g -O1 -fsanitize=address,undefined main.cpp Demos.cpp containers/visual/Tui.cpp
g++ -std=c++23 -g -O1 -fsanitize=thread main.cpp Demos.cpp containers/visual/Tui.cpp
```

Después de los cambios, los tres corren sin errores, y el caso de reentrada en `call` que antes se colgaba termina bien.
