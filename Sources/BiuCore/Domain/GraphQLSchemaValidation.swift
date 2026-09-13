import Foundation

public struct GraphQLSchemaValidationResult: Sendable, Hashable {
  public let diagnostics: [GraphQLSchemaDiagnostic]

  public init(diagnostics: [GraphQLSchemaDiagnostic] = []) {
    self.diagnostics = diagnostics
  }

  public var isValid: Bool {
    !diagnostics.contains { $0.severity == .error }
  }
}

public struct GraphQLSchemaValidator: Sendable {
  public init() {}

  public func validate(
    document: GraphQLExecutableDocument, schema: GraphQLSchema, variablesJSON: String? = nil,
    variablesOperation: GraphQLOperationDefinition? = nil
  ) -> GraphQLSchemaValidationResult {
    var context = Context(
      document: document, schema: schema, variablesJSON: variablesJSON,
      variablesOperation: variablesOperation)
    context.validate()
    return GraphQLSchemaValidationResult(diagnostics: context.diagnostics)
  }

  public func validate(
    document: String, schema: GraphQLSchema, variablesJSON: String? = nil,
    variablesOperation: GraphQLOperationDefinition? = nil
  ) throws -> GraphQLSchemaValidationResult {
    let executable = try GraphQLExecutableDocumentParser.parse(document)
    return validate(
      document: executable, schema: schema, variablesJSON: variablesJSON,
      variablesOperation: variablesOperation)
  }

  public func completions(
    for typeName: String, schema: GraphQLSchema, prefix: String = ""
  ) -> [GraphQLCompletionItem] {
    guard let type = schema.type(named: typeName) else { return [] }
    let trimmed = prefix.lowercased()
    var items = type.fields.map {
      GraphQLCompletionItem(
        label: $0.name, detail: $0.type.displayName, documentation: $0.description,
        deprecated: $0.deprecationReason != nil)
    }
    if type.kind == .object || type.kind == .interface {
      items.append(
        GraphQLCompletionItem(
          label: "__typename", detail: "String!", documentation: "The concrete GraphQL type name"))
    }
    return
      items
      .filter { trimmed.isEmpty || $0.label.lowercased().hasPrefix(trimmed) }
      .sorted { $0.label < $1.label }
  }

  public func argumentCompletions(
    for fieldName: String, on typeName: String, schema: GraphQLSchema, prefix: String = ""
  ) -> [GraphQLCompletionItem] {
    guard let field = schema.type(named: typeName)?.field(named: fieldName) else { return [] }
    let trimmed = prefix.lowercased()
    return field.arguments
      .map {
        GraphQLCompletionItem(
          label: $0.name, detail: $0.type.displayName, documentation: $0.description)
      }
      .filter { trimmed.isEmpty || $0.label.lowercased().hasPrefix(trimmed) }
      .sorted { $0.label < $1.label }
  }

  private struct Context {
    private struct FieldOccurrence {
      let field: GraphQLFieldSelection
      let parentType: GraphQLSchemaTypeDefinition
    }

    let document: GraphQLExecutableDocument
    let schema: GraphQLSchema
    let variablesJSON: String?
    let variablesOperation: GraphQLOperationDefinition?
    var diagnostics = [GraphQLSchemaDiagnostic]()
    var fragmentsByName: [String: GraphQLFragmentDefinition] = [:]

    mutating func validate() {
      fragmentsByName = Dictionary(uniqueKeysWithValues: document.fragments.map { ($0.name, $0) })
      for operation in document.operations {
        validateOperation(
          operation,
          shouldValidateProvidedVariables: variablesOperation == nil
            || variablesOperation == operation)
      }
      validateFragmentCycles()
      validateUnusedFragments()
    }

    mutating func validateOperation(
      _ operation: GraphQLOperationDefinition, shouldValidateProvidedVariables: Bool = true
    ) {
      guard let root = schema.rootType(for: operation.kind) else {
        add(
          "Schema does not define a \(operation.kind.rawValue) root type",
          at: operation.location, code: "missing_root")
        return
      }
      var variables = [String: GraphQLVariableDefinition]()
      for variable in operation.variables {
        if variables.updateValue(variable, forKey: variable.name) != nil {
          add(
            "Variable '$\(variable.name)' is defined more than once", at: variable.location,
            code: "duplicate_variable")
        }
        if !isInputType(variable.type) {
          add(
            "Variable '$\(variable.name)' must use an input type", at: variable.location,
            code: "variable_type")
        }
        if let defaultValue = variable.defaultValue {
          validateValue(
            defaultValue, expected: variable.type, variables: variables, at: variable.location)
        }
        validateDirectives(
          variable.directives, location: "VARIABLE_DEFINITION", variables: variables)
      }
      if shouldValidateProvidedVariables, let variablesJSON {
        validateProvidedVariables(
          variablesJSON, operation: operation, definitions: variables)
      }
      validateDirectives(
        operation.directives, location: operation.kind.rawValue.uppercased(), variables: variables)
      validateSelections(
        operation.selectionSet, on: root, variables: variables, visitedFragments: [])
    }

    mutating func validateSelections(
      _ selections: [GraphQLSelection], on type: GraphQLSchemaTypeDefinition,
      variables: [String: GraphQLVariableDefinition], visitedFragments: Set<String>
    ) {
      validateFieldConflicts(in: selections, on: type, visitedFragments: visitedFragments)
      for selection in selections {
        switch selection {
        case .field(let field):
          validateField(field, on: type, variables: variables, visitedFragments: visitedFragments)
        case .fragmentSpread(let name, let directives, let location):
          validateDirectives(directives, location: "FRAGMENT_SPREAD", variables: variables)
          guard let fragment = fragmentsByName[name] else {
            add("Fragment '\(name)' is not defined", at: location, code: "unknown_fragment")
            continue
          }
          guard let fragmentType = schema.type(named: fragment.typeCondition) else {
            add(
              "Fragment '\(name)' uses unknown type '\(fragment.typeCondition)'",
              at: fragment.location, code: "fragment_type")
            continue
          }
          guard typesCanOverlap(type, fragmentType) else {
            add(
              "Fragment '\(name)' cannot be spread on '\(type.name)'", at: location,
              code: "fragment_overlap")
            continue
          }
          if !visitedFragments.contains(name) {
            validateDirectives(
              fragment.directives, location: "FRAGMENT_DEFINITION", variables: variables)
            validateSelections(
              fragment.selectionSet, on: fragmentType, variables: variables,
              visitedFragments: visitedFragments.union([name]))
          }
        case .inlineFragment(let fragment):
          validateDirectives(fragment.directives, location: "INLINE_FRAGMENT", variables: variables)
          let target: GraphQLSchemaTypeDefinition
          if let typeCondition = fragment.typeCondition {
            guard let condition = schema.type(named: typeCondition) else {
              add(
                "Inline fragment uses unknown type '\(typeCondition)'", at: fragment.location,
                code: "fragment_type")
              continue
            }
            guard typesCanOverlap(type, condition) else {
              add(
                "Inline fragment cannot be spread on '\(typeCondition)'", at: fragment.location,
                code: "fragment_overlap")
              continue
            }
            target = condition
          } else {
            target = type
          }
          validateSelections(
            fragment.selectionSet, on: target, variables: variables,
            visitedFragments: visitedFragments)
        }
      }
    }

    mutating func validateFieldConflicts(
      in selections: [GraphQLSelection], on type: GraphQLSchemaTypeDefinition,
      visitedFragments: Set<String>
    ) {
      let occurrences = collectFieldOccurrences(
        in: selections, on: type, visitedFragments: visitedFragments)
      var firstByResponseName = [String: FieldOccurrence]()
      for occurrence in occurrences {
        let responseName = occurrence.field.alias ?? occurrence.field.name
        guard let first = firstByResponseName[responseName] else {
          firstByResponseName[responseName] = occurrence
          continue
        }
        guard typesCanOverlap(first.parentType, occurrence.parentType) else { continue }
        guard
          first.field.name != occurrence.field.name
            || !argumentsMatch(first.field.arguments, occurrence.field.arguments)
        else { continue }
        add(
          "Fields '\(responseName)' conflict because they select different fields or arguments",
          at: occurrence.field.location, code: "field_conflict")
      }
    }

    private func collectFieldOccurrences(
      in selections: [GraphQLSelection], on type: GraphQLSchemaTypeDefinition,
      visitedFragments: Set<String>
    ) -> [FieldOccurrence] {
      var result = [FieldOccurrence]()
      for selection in selections {
        switch selection {
        case .field(let field):
          result.append(FieldOccurrence(field: field, parentType: type))
        case .fragmentSpread(let name, _, _):
          guard !visitedFragments.contains(name),
            let fragment = fragmentsByName[name],
            let fragmentType = schema.type(named: fragment.typeCondition)
          else { continue }
          result += collectFieldOccurrences(
            in: fragment.selectionSet, on: fragmentType,
            visitedFragments: visitedFragments.union([name]))
        case .inlineFragment(let fragment):
          let target: GraphQLSchemaTypeDefinition
          if let typeCondition = fragment.typeCondition,
            let condition = schema.type(named: typeCondition)
          {
            target = condition
          } else if fragment.typeCondition == nil {
            target = type
          } else {
            continue
          }
          result += collectFieldOccurrences(
            in: fragment.selectionSet, on: target, visitedFragments: visitedFragments)
        }
      }
      return result
    }

    func argumentsMatch(_ lhs: [GraphQLArgument], _ rhs: [GraphQLArgument]) -> Bool {
      let left = Dictionary(
        lhs.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
      let right = Dictionary(
        rhs.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
      return left == right
    }

    mutating func validateField(
      _ field: GraphQLFieldSelection, on type: GraphQLSchemaTypeDefinition,
      variables: [String: GraphQLVariableDefinition], visitedFragments: Set<String>
    ) {
      if field.name == "__typename" {
        if !field.arguments.isEmpty {
          add(
            "Field '__typename' does not accept arguments", at: field.location,
            code: "unknown_argument")
        }
        if !field.selectionSet.isEmpty {
          add(
            "Field '__typename' must not have a selection set", at: field.location,
            code: "scalar_selection")
        }
        return
      }
      let fieldDefinition: GraphQLSchemaFieldDefinition?
      if field.name == "__schema", type.name == schema.queryTypeName {
        fieldDefinition = GraphQLSchemaFieldDefinition(name: "__schema", type: .named("__Schema"))
      } else if field.name == "__type", type.name == schema.queryTypeName {
        fieldDefinition = GraphQLSchemaFieldDefinition(
          name: "__type", type: .named("__Type"),
          arguments: [
            GraphQLSchemaArgumentDefinition(name: "name", type: .nonNull(.named("String")))
          ])
      } else {
        fieldDefinition = type.field(named: field.name)
      }
      guard let fieldDefinition else {
        add(
          "Field '\(field.name)' does not exist on type '\(type.name)'", at: field.location,
          code: "unknown_field")
        return
      }
      let expectedArguments = Dictionary(
        fieldDefinition.arguments.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
      var seenArguments = Set<String>()
      for argument in field.arguments {
        guard let definition = expectedArguments[argument.name] else {
          add(
            "Argument '\(argument.name)' is not defined on field '\(field.name)'",
            at: argument.location, code: "unknown_argument")
          continue
        }
        guard seenArguments.insert(argument.name).inserted else {
          add(
            "Argument '\(argument.name)' is specified more than once", at: argument.location,
            code: "duplicate_argument")
          continue
        }
        validateValue(
          argument.value, expected: definition.type, variables: variables, at: argument.location)
      }
      for argument in fieldDefinition.arguments
      where argument.type.isNonNull && argument.defaultValue == nil {
        guard seenArguments.contains(argument.name) else {
          add(
            "Required argument '\(argument.name)' is missing on field '\(field.name)'",
            at: field.location, code: "missing_argument")
          continue
        }
      }
      validateDirectives(field.directives, location: "FIELD", variables: variables)
      let returnType = schema.type(named: fieldDefinition.type.namedType)
      let isComposite =
        returnType.map { isCompositeType($0.kind) }
        ?? fieldDefinition.type.namedType.hasPrefix("__")
      if field.selectionSet.isEmpty {
        if isComposite {
          add(
            "Field '\(field.name)' of type '\(fieldDefinition.type.displayName)' must have a selection set",
            at: field.location, code: "missing_selection")
        }
      } else if !isComposite {
        add(
          "Field '\(field.name)' of scalar type '\(fieldDefinition.type.displayName)' must not have a selection set",
          at: field.location, code: "scalar_selection")
      } else if let returnType {
        validateSelections(
          field.selectionSet, on: returnType, variables: variables,
          visitedFragments: visitedFragments)
      }
    }

    mutating func validateDirectives(
      _ directives: [GraphQLDirective], location: String,
      variables: [String: GraphQLVariableDefinition]
    ) {
      let builtIns: [String: GraphQLSchemaDirectiveDefinition] = [
        "skip": GraphQLSchemaDirectiveDefinition(
          name: "skip",
          arguments: [
            GraphQLSchemaArgumentDefinition(name: "if", type: .nonNull(.named("Boolean")))
          ], locations: ["FIELD", "FRAGMENT_SPREAD", "INLINE_FRAGMENT"]),
        "include": GraphQLSchemaDirectiveDefinition(
          name: "include",
          arguments: [
            GraphQLSchemaArgumentDefinition(name: "if", type: .nonNull(.named("Boolean")))
          ], locations: ["FIELD", "FRAGMENT_SPREAD", "INLINE_FRAGMENT"]),
        "deprecated": GraphQLSchemaDirectiveDefinition(
          name: "deprecated",
          arguments: [
            GraphQLSchemaArgumentDefinition(
              name: "reason", type: .named("String"), defaultValue: "No longer supported")
          ], locations: ["FIELD_DEFINITION", "ENUM_VALUE"]),
      ]
      var usedDirectiveNames = Set<String>()
      for directive in directives {
        guard let definition = schema.directive(named: directive.name) ?? builtIns[directive.name]
        else {
          add(
            "Directive '@\(directive.name)' is not defined", at: directive.location,
            code: "unknown_directive")
          continue
        }
        if !usedDirectiveNames.insert(directive.name).inserted && !definition.isRepeatable {
          add(
            "Directive '@\(directive.name)' may be used only once at \(location)",
            at: directive.location, code: "duplicate_directive")
        }
        if !definition.locations.isEmpty,
          !definition.locations.contains(where: {
            $0.caseInsensitiveCompare(location) == .orderedSame
          })
        {
          add(
            "Directive '@\(directive.name)' is not allowed at \(location)",
            at: directive.location, code: "directive_location")
        }
        let expectedArguments = Dictionary(
          definition.arguments.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for argument in directive.arguments {
          guard let expected = expectedArguments[argument.name] else {
            add(
              "Argument '\(argument.name)' is not defined on directive '@\(directive.name)'",
              at: argument.location, code: "unknown_argument")
            continue
          }
          guard seen.insert(argument.name).inserted else {
            add(
              "Directive argument '\(argument.name)' is specified more than once",
              at: argument.location, code: "duplicate_argument")
            continue
          }
          validateValue(
            argument.value, expected: expected.type, variables: variables, at: argument.location)
        }
        for argument in definition.arguments
        where argument.type.isNonNull && argument.defaultValue == nil
          && !seen.contains(argument.name)
        {
          add(
            "Required directive argument '\(argument.name)' is missing", at: directive.location,
            code: "missing_argument")
        }
      }
    }

    mutating func validateValue(
      _ value: GraphQLValue, expected: GraphQLTypeReference,
      variables: [String: GraphQLVariableDefinition], at location: GraphQLSourceLocation
    ) {
      if case .variable(let name) = value {
        guard let definition = variables[name] else {
          add("Variable '$\(name)' is not defined", at: location, code: "unknown_variable")
          return
        }
        if !variableType(definition, canBeUsedAs: expected) {
          add(
            "Variable '$\(name)' of type '\(definition.type.displayName)' cannot be used where '\(expected.displayName)' is expected",
            at: location, code: "variable_type")
        }
        return
      }
      if case .null = value {
        if expected.isNonNull {
          add(
            "Null cannot be used for non-null type '\(expected.displayName)'", at: location,
            code: "null_value")
        }
        return
      }
      let inner: GraphQLTypeReference
      if case .nonNull(let nested) = expected { inner = nested } else { inner = expected }
      if case .list(let element) = inner {
        if case .list(let values) = value {
          for elementValue in values {
            validateValue(elementValue, expected: element, variables: variables, at: location)
          }
        } else {
          validateValue(value, expected: element, variables: variables, at: location)
        }
        return
      }
      guard case .named(let name) = inner else { return }
      if GraphQLSchemaValidator.builtInScalarNames.contains(name) {
        validateBuiltInScalarValue(value, name: name, at: location)
        return
      }
      guard let type = schema.type(named: name) else {
        add("Input type '\(name)' is not defined", at: location, code: "input_type")
        return
      }
      switch type.kind {
      case .enumeration:
        guard case .enumValue(let enumValue) = value,
          type.enumValues.contains(where: { $0.name == enumValue })
        else {
          add("Value is not a member of enum '\(name)'", at: location, code: "enum_value")
          return
        }
      case .inputObject:
        guard case .object(let fields) = value else {
          add("Input value must be an object of type '\(name)'", at: location, code: "input_value")
          return
        }
        let definitions = Dictionary(
          type.inputFields.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for field in fields {
          guard let definition = definitions[field.name] else {
            add(
              "Input field '\(field.name)' is not defined on '\(name)'", at: location,
              code: "input_field")
            continue
          }
          seen.insert(field.name)
          validateValue(
            field.value, expected: definition.type, variables: variables, at: field.location)
        }
        for definition in type.inputFields
        where definition.type.isNonNull && definition.defaultValue == nil
          && !seen.contains(definition.name)
        {
          add(
            "Required input field '\(definition.name)' is missing on '\(name)'", at: location,
            code: "missing_input_field")
        }
      default:
        break
      }
    }

    mutating func validateBuiltInScalarValue(
      _ value: GraphQLValue, name: String, at location: GraphQLSourceLocation
    ) {
      if name == "Int", !isInteger(value) {
        add("Value is not a valid Int", at: location, code: "scalar_value")
      } else if name == "Float", !isNumeric(value) {
        add("Value is not a valid Float", at: location, code: "scalar_value")
      } else if name == "Boolean", !isBoolean(value) {
        add("Value is not a valid Boolean", at: location, code: "scalar_value")
      } else if name == "String", !isString(value) {
        add("Value is not a valid String", at: location, code: "scalar_value")
      } else if name == "ID", !isID(value) {
        add("Value is not a valid ID", at: location, code: "scalar_value")
      }
    }

    mutating func validateProvidedVariables(
      _ json: String, operation: GraphQLOperationDefinition,
      definitions: [String: GraphQLVariableDefinition]
    ) {
      guard let data = json.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else {
        add(
          "GraphQL variables must be a JSON object", at: operation.location, code: "variable_value")
        return
      }
      for definition in definitions.values {
        guard let value = object[definition.name] else {
          if definition.type.isNonNull && definition.defaultValue == nil {
            add(
              "Required variable '$\(definition.name)' was not provided", at: definition.location,
              code: "missing_variable")
          }
          continue
        }
        if value is NSNull {
          if definition.type.isNonNull, definition.defaultValue == nil {
            add(
              "Required variable '$\(definition.name)' was not provided", at: definition.location,
              code: "missing_variable")
          } else if definition.type.isNonNull {
            add(
              "Variable '$\(definition.name)' does not match type '\(definition.type.displayName)'",
              at: definition.location, code: "variable_value")
          }
          continue
        }
        if !jsonValue(value, conformsTo: definition.type) {
          add(
            "Variable '$\(definition.name)' does not match type '\(definition.type.displayName)'",
            at: definition.location, code: "variable_value")
        }
      }
      _ = operation
    }

    mutating func validateFragmentCycles() {
      for fragment in document.fragments {
        var path = [String]()
        visitFragment(fragment.name, path: &path)
      }
    }

    mutating func visitFragment(_ name: String, path: inout [String]) {
      if let cycleStart = path.firstIndex(of: name) {
        let cycle = (path[cycleStart...] + [name]).joined(separator: " → ")
        if !diagnostics.contains(where: {
          $0.code == "fragment_cycle" && $0.message.contains(cycle)
        }) {
          add(
            "Fragment cycle detected: \(cycle)", at: fragmentsByName[name]?.location,
            code: "fragment_cycle")
        }
        return
      }
      guard let fragment = fragmentsByName[name] else { return }
      path.append(name)
      for selection in fragment.selectionSet {
        if case .fragmentSpread(let child, _, _) = selection { visitFragment(child, path: &path) }
        if case .inlineFragment(let inline) = selection {
          visitFragmentSpreads(in: inline.selectionSet, path: &path)
        }
        if case .field(let field) = selection {
          visitFragmentSpreads(in: field.selectionSet, path: &path)
        }
      }
      path.removeLast()
    }

    mutating func visitFragmentSpreads(in selections: [GraphQLSelection], path: inout [String]) {
      for selection in selections {
        switch selection {
        case .fragmentSpread(let child, _, _): visitFragment(child, path: &path)
        case .inlineFragment(let inline): visitFragmentSpreads(in: inline.selectionSet, path: &path)
        case .field(let field): visitFragmentSpreads(in: field.selectionSet, path: &path)
        }
      }
    }

    mutating func validateUnusedFragments() {
      var used = Set<String>()
      for operation in document.operations {
        collectFragmentSpreads(in: operation.selectionSet, into: &used)
      }
      for fragment in document.fragments where !used.contains(fragment.name) {
        add(
          "Fragment '\(fragment.name)' is never used", severity: .warning, at: fragment.location,
          code: "unused_fragment")
      }
    }

    func collectFragmentSpreads(in selections: [GraphQLSelection], into used: inout Set<String>) {
      for selection in selections {
        switch selection {
        case .fragmentSpread(let name, _, _):
          guard used.insert(name).inserted, let fragment = fragmentsByName[name] else { continue }
          collectFragmentSpreads(in: fragment.selectionSet, into: &used)
        case .inlineFragment(let inline):
          collectFragmentSpreads(in: inline.selectionSet, into: &used)
        case .field(let field): collectFragmentSpreads(in: field.selectionSet, into: &used)
        }
      }
    }

    func isInputType(_ type: GraphQLTypeReference) -> Bool {
      let named = type.namedType
      guard let definition = schema.type(named: named) else {
        return GraphQLSchemaValidator.builtInScalarNames.contains(named)
      }
      return definition.kind == .scalar || definition.kind == .enumeration
        || definition.kind == .inputObject
    }

    func isCompositeType(_ kind: GraphQLSchemaTypeKind) -> Bool {
      kind == .object || kind == .interface || kind == .union
    }

    func typesCanOverlap(_ left: GraphQLSchemaTypeDefinition, _ right: GraphQLSchemaTypeDefinition)
      -> Bool
    {
      if left.name == right.name { return true }
      if left.kind == .union && left.possibleTypes.contains(right.name) { return true }
      if right.kind == .union && right.possibleTypes.contains(left.name) { return true }
      if left.kind == .interface && right.interfaces.contains(left.name) { return true }
      if right.kind == .interface && left.interfaces.contains(right.name) { return true }
      if left.kind == .interface, right.kind == .interface {
        return !Set(left.possibleTypes).intersection(right.possibleTypes).isEmpty
      }
      return false
    }

    func variableType(
      _ variable: GraphQLVariableDefinition, canBeUsedAs expected: GraphQLTypeReference
    ) -> Bool {
      if variable.type == expected { return true }
      if case .nonNull(let variableInner) = variable.type, variableInner == expected { return true }
      if case .nonNull(let expectedInner) = expected, variable.type == expectedInner {
        return variable.defaultValue != nil
      }
      return false
    }

    func jsonValue(_ value: Any, conformsTo type: GraphQLTypeReference) -> Bool {
      if value is NSNull { return !type.isNonNull }
      let inner: GraphQLTypeReference = {
        if case .nonNull(let nested) = type { return nested }
        return type
      }()
      if case .list(let element) = inner {
        if let values = value as? [Any] {
          return values.allSatisfy { jsonValue($0, conformsTo: element) }
        }
        return jsonValue(value, conformsTo: element)
      }
      switch inner.namedType {
      case "Int": return isJSONInteger(value)
      case "Float": return isJSONNumber(value)
      case "Boolean": return isJSONBoolean(value)
      case "String": return value is String
      case "ID": return value is String || isJSONInteger(value)
      default:
        guard let definition = schema.type(named: inner.namedType) else {
          // Custom scalars define their own input coercion on the server. The only portable local
          // check is that the value came from valid JSON; enums and input objects are checked below.
          return true
        }
        switch definition.kind {
        case .enumeration:
          guard let value = value as? String else { return false }
          return definition.enumValues.contains { $0.name == value }
        case .inputObject:
          guard let object = value as? [String: Any] else { return false }
          let fields = Dictionary(
            definition.inputFields.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
          for (name, value) in object {
            guard let field = fields[name], jsonValue(value, conformsTo: field.type) else {
              return false
            }
          }
          for field in definition.inputFields
          where field.type.isNonNull && field.defaultValue == nil
            && (object[field.name] == nil || object[field.name] is NSNull)
          {
            return false
          }
          return true
        case .scalar:
          // Custom scalar coercion is implementation-defined by the GraphQL server.
          return true
        case .object, .interface, .union:
          return false
        }
      }
    }

    func isJSONNumber(_ value: Any) -> Bool {
      guard let number = value as? NSNumber, !isJSONBoolean(value) else { return false }
      return number.doubleValue.isFinite
    }

    func isJSONInteger(_ value: Any) -> Bool {
      guard isJSONNumber(value), let number = value as? NSNumber else { return false }
      let doubleValue = number.doubleValue
      return doubleValue.rounded() == doubleValue
        && doubleValue >= Double(Int32.min) && doubleValue <= Double(Int32.max)
    }

    func isJSONBoolean(_ value: Any) -> Bool {
      guard let number = value as? NSNumber else { return false }
      return String(cString: number.objCType) == "c"
    }

    func isInteger(_ value: GraphQLValue) -> Bool {
      if case .integer = value { return true }
      return false
    }

    func isNumeric(_ value: GraphQLValue) -> Bool {
      switch value {
      case .integer, .float: return true
      default: return false
      }
    }

    func isBoolean(_ value: GraphQLValue) -> Bool {
      if case .boolean = value { return true }
      return false
    }

    func isString(_ value: GraphQLValue) -> Bool {
      if case .string = value { return true }
      return false
    }

    func isID(_ value: GraphQLValue) -> Bool {
      switch value {
      case .integer, .string: return true
      default: return false
      }
    }

    mutating func add(
      _ message: String, severity: GraphQLSchemaDiagnosticSeverity = .error,
      at location: GraphQLSourceLocation?, code: String
    ) {
      diagnostics.append(
        GraphQLSchemaDiagnostic(
          message: message, severity: severity, location: location, code: code))
    }
  }

  private static let builtInScalarNames: Set<String> = ["Int", "Float", "String", "Boolean", "ID"]
}
