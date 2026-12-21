# Explicación método por método: `HashTable`, `Sha256` y `MerkleTree`

Guía de la lógica de `containers/hashing/hashtable.h`, `containers/hashing/sha256.h` y `containers/trees/merkletree.h`. Para el contexto general ver `03_hashtable.md`, `11_sha256.md` y `06_merkle_tree.md`.

---

# Parte 1. `hashtable.h`

## Idea general

`HashTable<Traits>` es un diccionario con interfaz de `std::map`, pero **sin función hash ni cubetas**. Por dentro es un árbol ordenado por clave (un `AVLTree` por defecto):

El `Traits` lo arma `HashTableTraits<Key, Value, Comparator, TreeType>`, que solo define `key_type`, `mapped_type` y `Tree`. El cuarto parámetro es el árbol: por defecto `AVLTree<AVLTraits<Key, Comparator, Value>>`, pero sirve cualquier árbol con la misma interfaz (por ejemplo un BST sin balanceo, o un árbol balanceado futuro). Para el caso normal está el alias `HashTableOf<Key, Value, Comparator>` en `aliases.h`.

- la **clave** se guarda en el `value` del nodo (es lo que el árbol compara),
- el **valor** se guarda en el `ref` del nodo (el árbol no lo mira).

Buscar, insertar y borrar cuestan O(log n) y el recorrido sale ordenado por clave.

## Tipos

| Alias | Qué es |
|---|---|
| `Tree` | `Traits::Tree`, el árbol interno (un AVL por defecto) |
| `value_type` | `std::pair<const Key, Value>`, como en `std::map` |
| `iterator` / `const_iterator` | `EntryIterator` sobre el iterador progresivo del árbol |
| `reverse_iterator` / `const_reverse_iterator` | `EntryIterator` sobre el iterador regresivo |

## `EntryIterator` (clase privada)

El iterador del árbol devuelve nodos. `EntryIterator` lo envuelve para que al desreferenciar se obtenga un par `(clave, valor)`.

| Miembro | Lógica |
|---|---|
| `EntryIterator(it)` | Guarda el iterador del árbol. |
| Constructor de conversión | Permite pasar de iterador modificable a constante (`V` → `const V`). |
| `operator*` | Toma el nodo, y devuelve `{node.getValue(), node.ref()}`: clave como `const&` y valor como `&`. Se hace `const_cast` porque el iterador del árbol da nodos constantes, pero el valor sí debe poder modificarse. |
| `operator->` | Un par temporal no tiene dirección estable, así que devuelve un `Arrow` que contiene el par y a su vez expone `operator->`. Con eso funciona `it->first` / `it->second`. |
| `operator++` (pre y post) | Avanza el iterador del árbol (siguiente clave en orden). |
| `operator==` | Dos iteradores son iguales si lo son sus iteradores del árbol. |

`wrap(self, it)` decide si el iterador resultante es constante o no según si la tabla (`self`) es `const`.

## Métodos públicos

| Método | Lógica |
|---|---|
| `HashTable()` | Tabla vacía. |
| `HashTable(initializer_list)` | Recorre los pares y llama `insert_unique` en el árbol: si una clave se repite, **gana la primera**. |
| `begin()` / `end()` | Iteradores al primer elemento y de fin, en orden de clave. Usan *deducing this* (`this Self& self`) para devolver versión constante o no con una sola definición. |
| `rbegin()` / `rend()` | Igual pero del último al primero. |
| `operator[](key)` | Delega en `m_tree[key]`: si la clave no existe la **inserta con valor por defecto** y devuelve la referencia al valor. |
| `at(key)` | Usa `find`; si da `end()` lanza `std::out_of_range`, si no devuelve `it->second`. No inserta nunca. |
| `insert(entry)` | Llama `try_insert(clave, valor)` del árbol. Devuelve `{iterador, inserted}`; si la clave ya existía, **no sobrescribe** y `inserted` es `false`. |
| `emplace(args...)` | Construye un `value_type` con `args` y llama `insert`. |
| `find(key)` | `m_tree.locate(key)` envuelto en iterador; `end()` si no está. |
| `contains(key)` | Pregunta al árbol si existe la clave. |
| `remove(key)` | Borra del árbol; devuelve `false` si no existía. |
| `erase(key)` | Igual que `remove` pero devuelve la cantidad borrada (0 o 1), como `std::map`. |
| `erase(it)` | Guarda `next = it++` (así `it` ya apunta a la siguiente entrada), borra por la clave de `next` y devuelve `it`. El truco evita invalidar el iterador que se devuelve. |
| `empty()` / `size()` | Delegan en el árbol. |
| `clear()` | Vacía el árbol. |
| `PreOrder()` | Recorrido en preorden del AVL interno (útil para ver la forma del árbol). |
| `print_tree(os, layout)` | Dibuja el AVL (vertical u horizontal). |
| `operator<<` / `operator>>` | Escribe/lee el formato `[(clave,valor),...]` delegando en el árbol. |

---

# Parte 2. `sha256.h`

## Idea general

SHA-256 (FIPS 180-4) convierte cualquier mensaje en 32 bytes. Procesa el mensaje en **bloques de 64 bytes**, manteniendo un estado de 8 palabras de 32 bits (`m_h`) que se va mezclando con cada bloque. El archivo contiene cuatro piezas: `Sha256Digest`, `Sha256`, `Sha256MerkleHasher` y `BitcoinMerkleHasher`.

## `Sha256Digest`

Resultado del hash: un `std::array<uint8_t, 32>`.

| Miembro | Lógica |
|---|---|
| `operator==` | Comparación byte a byte (`= default`). |
| `from_display_hex(hex)` | Lee 64 dígitos hexadecimales de dos en dos con `from_chars` y los guarda **en orden inverso** (`bytes[31 - i]`). Bitcoin muestra los hashes (txid, raíz) al revés de como se calculan. No valida la entrada. |
| `display_hex()` | Operación inversa: recorre los bytes con `rbegin()..rend()` y los escribe como hex de 2 dígitos con ceros a la izquierda. |
| `operator<<` | Escribe el hex en orden natural. Guarda y restaura los flags del stream para no dejarlo en modo hexadecimal. |
| `operator>>` | Lee 64 dígitos hex en orden natural (la inversa de `<<`). Si alguno no es hex o faltan, deja el stream en fallo y el digest no cambia. |

## `Sha256` — interfaz pública

| Método | Lógica |
|---|---|
| `Sha256()` | Copia los 8 valores iniciales del estándar (`InitialState`) a `m_h`. |
| `update(data, len)` | Suma `len` a `m_total`. Copia bytes al buffer `m_buf` hasta llenarlo (64 bytes); cuando se llena llama `compress` y lo vacía. Permite llamarlo muchas veces con trozos de cualquier tamaño. |
| `finish()` | **Padding**: guarda la longitud en bits, añade el byte `0x80`, luego ceros hasta que queden 8 bytes libres en el bloque, y escribe la longitud como entero de 64 bits big-endian (al llenar el bloque, `update` dispara el último `compress`). Después vuelca `m_h[0..7]` como 32 bytes big-endian. No reutilizar el objeto después. |
| `hash(data, len)` | Atajo estático: crea un `Sha256`, `update`, `finish`. |
| `hash(string_view)` | Lo mismo para una cadena. |

## `Sha256` — funciones internas

| Función | Lógica |
|---|---|
| `rotr(x, n)` | Rotación a la derecha de 32 bits: `(x >> n) \| (x << (32 - n))`. |
| `big_sigma(x, r)` (Σ) | XOR de tres rotaciones de `x`. Se usa con `BigSigma0{2,13,22}` y `BigSigma1{6,11,25}`. |
| `small_sigma(x, r)` (σ) | XOR de dos rotaciones y un **desplazamiento** (no rotación). Se usa con `SmallSigma0{7,18,3}` y `SmallSigma1{17,19,10}`. |
| `choose(e,f,g)` (Ch) | `(e & f) ^ (~e & g)`: cada bit de `e` elige entre el bit de `f` y el de `g`. |
| `majority(a,b,c)` (Maj) | Bit mayoritario de los tres. |
| `compress(block)` | Ver abajo. |

### `compress(block)`, paso a paso

1. **Mensaje programado `w[64]`**: las primeras 16 palabras salen del bloque (4 bytes big-endian cada una). Las 48 restantes se calculan: `w[i] = w[i-16] + σ0(w[i-15]) + w[i-7] + σ1(w[i-2])`.
2. **Variables de trabajo**: `a..h` se inicializan con el estado `m_h`.
3. **64 rondas**:
   - `t1 = h + Σ1(e) + Ch(e,f,g) + K[i] + w[i]`
   - `t2 = Σ0(a) + Maj(a,b,c)`
   - se desplazan las variables (`h=g, g=f, f=e, e=d+t1, d=c, c=b, b=a, a=t1+t2`).
4. **Acumulación**: se suma `a..h` al estado `m_h` (suma mod 2³²).

`K` son 64 constantes del estándar (parte fraccionaria de las raíces cúbicas de los primeros 64 primos) e `InitialState` las de las raíces cuadradas de los primeros 8.

## `Sha256MerkleHasher<T>`

Hasher para el `MerkleTree` genérico. Usa **separación de dominio** para que una hoja nunca pueda confundirse con un nodo interno.

| Método | Lógica |
|---|---|
| `leaf(data)` | `SHA256(0x00 \|\| bytes(data))`. Si `T` es convertible a `string_view` usa sus caracteres; si no, exige `trivially_copyable` y hashea los bytes crudos. |
| `combine(left, right)` | `SHA256(0x01 \|\| left \|\| right)`. |

Limitación: para tipos con punteros hay que escribir otro hasher.

## `BitcoinMerkleHasher`

Reproduce el árbol de Bitcoin.

| Miembro | Lógica |
|---|---|
| `duplicate_odd = true` | Avisa al `MerkleTree` de que un nodo sin pareja se combina consigo mismo. |
| `leaf(txid)` | Devuelve el txid tal cual: las hojas ya son hashes. |
| `combine(left, right)` | **Doble SHA-256** de `left \|\| right`: `SHA256(SHA256(left \|\| right))`. |

---

# Parte 3. `merkletree.h`

## Idea general

Un árbol de Merkle guarda en cada **hoja** el hash de un bloque de datos y en cada **nodo interno** el hash de sus dos hijos. La **raíz** resume todos los datos: si cambia un solo bloque, cambia la raíz. Además permite probar que un bloque pertenece al conjunto con solo O(log n) hashes (prueba de inclusión).

## `StdMerkleHasher<T>`

Hasher no criptográfico basado en `std::hash`, para demos.

| Método | Lógica |
|---|---|
| `mix(seed, v)` | Combina dos valores al estilo `boost::hash_combine` (constante áurea + desplazamientos). |
| `leaf(data)` | `mix(0x00, hash(data))`: prefijo 0x00 de hoja. |
| `combine(l, r)` | `mix(mix(0x01, l), r)`: prefijo 0x01 de nodo interno. |

## `MerkleNode<Digest>`

Nodo del árbol; hereda de `BinaryTreeNode`. Su `value` es el hash. En las hojas el `ref` es el **índice del bloque**; en los internos es `-1`. Por eso `is_leaf()` distingue hojas de nodos internos.

## Tipos

- `ProofStep { Digest sibling; bool sibling_is_right; }`: un paso de la prueba, el hash hermano y de qué lado va al combinar.
- `Proof`: vector de `ProofStep` desde la hoja hasta la raíz.
- `m_leaves`: vector de punteros a las hojas, en orden de bloques. Da acceso O(1) a cualquier hoja.
- `dup_odd`: constante en tiempo de compilación, `true` si el hasher define `duplicate_odd`.

## Métodos privados

| Método | Lógica |
|---|---|
| `second_hash(parent)` | Hash del segundo operando de un padre: el hijo derecho, o el izquierdo si el derecho es nulo (nodo duplicado). |
| `join(next, left, right)` | Crea el padre con `combine(left, right)` (o `combine(left, left)` si `right` es nulo), lo enlaza con sus hijos y lo agrega al nivel `next`. Si `push_back` falla, desengancha los hijos antes de borrar el padre para no liberarlos dos veces, y relanza. |
| `make_parent(left, right)` | Crea un nodo interno con `combine` y los hijos dados, sin tocar los padres de los hijos. Lo usan `join` y `push_back`. |
| `spine_child(node)` | Hijo por el que sigue la columna derecha: el derecho, o el izquierdo si el nodo duplicó al impar. |
| `release_spine(top, stop)` | Libera los nodos internos de la columna derecha desde `top` hasta `stop` (sin incluirlo), sin liberar los hijos. |
| `adopt_spine(top, stop)` | Pone `m_pParent` en los hijos de cada nodo de la columna derecha. |
| `discard(level, from)` | Destruye los subárboles de un nivel desde la posición `from`; se usa para limpiar si hay una excepción. |
| `build()` | Construye el árbol por niveles (ver abajo). |
| `collect_leaves()` | Reconstruye `m_leaves` recorriendo el árbol en inorden y quedándose con los nodos hoja. Se usa tras copiar. |

### `build()`, paso a paso

1. Copia `m_leaves` al nivel actual `level`.
2. Mientras `level` tenga más de un nodo:
   - Recorre de dos en dos y llama `join` para crear los padres del nivel `next`.
   - Si sobra uno sin pareja: con `duplicate_odd` se combina consigo mismo (`join` con `right = nullptr`); si no, **sube tal cual** al nivel siguiente.
   - `level.swap(next)`.
3. La raíz es el único nodo que queda (o `nullptr` si no había hojas).

Si algo lanza excepción, libera todo lo creado, vacía `m_leaves` y relanza: el árbol queda vacío, sin fugas.

## Métodos públicos

| Método | Lógica | Costo |
|---|---|---|
| `MerkleTree()` | Árbol vacío. | O(1) |
| `MerkleTree(first, last)` | Crea una hoja por bloque con `Hasher::leaf`, usando `unique_ptr` para no filtrar memoria si falla el `push_back`; luego `build()`. | O(n) |
| `MerkleTree(initializer_list)` | Delega en el constructor de rango. | O(n) |
| `MerkleTree(first, last, digest_of)` (privado) | Igual que el de rango, pero el hash de cada hoja lo da `digest_of` en vez de `Hasher::leaf`. Lo usa `operator>>` para crear hojas a partir de hashes ya calculados. | O(n) |
| Constructor de copia | Copia profunda con la clase base y `collect_leaves()` para rehacer `m_leaves`. | O(n) |
| Constructor de movimiento | Hace `swap` con `other`, que queda vacío. | O(1) |
| `operator=` | Copy-and-swap: recibe por valor y hace `swap`. | — |
| `swap(other)` | Con `scoped_lock` sobre ambos mutex intercambia raíz y hojas. | O(1) |
| `size()` | Cantidad de hojas (bloques). | O(1) |
| `operator<<` | Escribe `[(hash,ref),...]` recorriendo los nodos en PostOrder (hojas con su índice, internos con `-1`). Lo da `PrintableOp`. | O(n) |
| `operator>>` | Lee ese mismo formato. Toma solo las hojas del texto (`ref >= 0`), rehace los nodos internos con `build()` y compara todo el árbol con el texto, nodo por nodo. Si algo no coincide (hash alterado, hojas desordenadas, formato roto) el stream queda en fallo y **el árbol no cambia**. Como los internos se recalculan, un texto no puede traer una raíz falsa. | O(n) |
| `root_hash()` | Con el mutex tomado, devuelve el valor de la raíz; lanza `logic_error` si está vacío. | O(1) |
| `push_back(block)` / `append(block)` | Incremental: halla los picos según los bits de `n`, crea la hoja nueva y rehace solo la columna derecha que une los picos (como sumar 1 a un contador binario). Si falla, el árbol no cambia. | O(log n) |
| `update(index, block)` | Reemplaza el hash de la hoja y sube por `m_pParent` recalculando `combine(hijo izq, second_hash)` hasta la raíz. Solo toca un camino. Lanza `out_of_range` si el índice no existe. | O(log n) |
| `proof(index)` | Parte de la hoja y sube hasta la raíz; en cada nivel guarda el hash del hermano y de qué lado está. Si no hay hermano (nodo duplicado), el hermano es el propio nodo. | O(log n) |
| `verify(block, steps, root)` (estático) | Calcula `leaf(block)` y por cada paso hace `combine(hash, sibling)` o `combine(sibling, hash)` según `sibling_is_right`. Es válido si el resultado es igual a `root`. No necesita el árbol, solo la raíz conocida. | O(log n) |

## Ejemplo de flujo

```cpp
using Tree = MerkleTree<MerkleTraits<std::string, Sha256MerkleHasher<std::string>>>;
Tree t{"a", "b", "c", "d"};

auto root  = t.root_hash();
auto proof = t.proof(2);                 // prueba para "c"
bool ok    = Tree::verify("c", proof, root);   // true
bool bad   = Tree::verify("x", proof, root);   // false

t.update(2, "C");                        // cambia solo el camino de "c"
// t.root_hash() != root
```

## Cómo se conectan los tres archivos

```
sha256.h
  Sha256  ──────────────►  Sha256MerkleHasher<T>  ┐
  (hash de bytes)          BitcoinMerkleHasher    ├─► Hasher del MerkleTree
                                                  ┘
merkletree.h
  MerkleTree<Traits>  usa  Hasher::leaf / Hasher::combine
  (hojas, build, update, proof, verify)

hashtable.h
  HashTable  ──►  AVLTree   (independiente de Sha256 y MerkleTree)
```

`HashTable` no depende de los otros dos; se explica junto a ellos porque comparte la base de árboles (`binarytree.h` / `avl.h`) con `MerkleTree`.
