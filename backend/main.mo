import Array "mo:core/Array";
import Char "mo:core/Char";
import Map "mo:core/Map";
import List "mo:core/List";
import Cycles "mo:core/Cycles";
import Principal "mo:core/Principal";
import Runtime "mo:core/Runtime";
import Sha256 "mo:sha2/Sha256";
import Text "mo:core/Text";
import Time "mo:core/Time";
import Timer "mo:core/Timer";
import Nat64 "mo:core/Nat64";
import Nat "mo:core/Nat";
import Nat8 "mo:core/Nat8";
import Int "mo:core/Int";
import Blob "mo:core/Blob";
import Treasury "Treasury";

persistent actor class Backend(recoveryAdmin : Principal, inviteSecret : Text) = self {
  type Link = { title : Text; url : Text };
  type Card = {
    id : Text;
    title : Text;
    description : Text;
    state : Text;
    owner : Text;
    blocked : Bool;
    evidence : [Link];
  };
  type SnapshotInput = {
    projectId : Text;
    title : Text;
    lead : Text;
    columns : [Text];
    cards : [Card];
    sourceRevision : Text;
    sourceUpdatedAt : Int;
  };
  type Snapshot = {
    data : SnapshotInput;
    revision : Nat;
    publishedAt : Int;
    publishedBy : Principal;
  };
  type CompletionEntry = { cardId : Text; completedAt : Int };
  type CardArchive = {
    projectId : Text;
    cardId : Text;
    card : Card;
    completedAt : Int;
    sourceRevision : Text;
    archivedAt : Int;
    archivedBy : Principal;
    manual : Bool;
    active : Bool;
    restored : Bool;
  };
  type Session = { principal : Principal; canRead : Bool; isAdmin : Bool };
  type Publisher = { projectId : Text; principal : Principal };
  type Definition = { term : Text; definition : Text; cardId : ?Text };
  type PresentationInput = { summary : Text; glossary : [Definition]; sourceRevision : Text };
  type Presentation = {
    projectId : Text;
    data : PresentationInput;
    publishedAt : Int;
    publishedBy : Principal;
  };
  type PlainSummaryInput = { summary : Text; sourceRevision : Text };
  type PlainSummary = {
    projectId : Text;
    data : PlainSummaryInput;
    publishedAt : Int;
    publishedBy : Principal;
  };
  type ProjectInfoInput = { repository : Text };
  type ProjectInfo = {
    projectId : Text;
    data : ProjectInfoInput;
    publishedAt : Int;
    publishedBy : Principal;
  };
  type PriorityItem = { id : Text; title : Text; status : Text; blockedReason : Text; nextAction : Text; cardIds : [Text] };
  type PriorityInput = { items : [PriorityItem]; sourceRevision : Text };
  type PriorityList = { projectId : Text; data : PriorityInput; publishedAt : Int; publishedBy : Principal };

  type ProductInput = { title : Text; cto : Text; summary : Text; projectIds : [Text] };
  type ProductPriorityItem = { projectId : Text; status : Text; blockedReason : Text; nextAction : Text };
  type Product = { id : Text; data : ProductInput; items : [ProductPriorityItem]; revision : Nat; updatedAt : Int; updatedBy : Principal };
  type ProductManager = { productId : Text; principal : Principal };
  var products : [Product] = [];
  var productManagers : [ProductManager] = [];

  let maxProjects = 30;
  let maxCardsPerProject = 500;
  let maxColumns = 12;
  let maxLinksPerCard = 8;
  let maxPublisherGrants = 1_000;
  let maxViewers = 1_000;
  let maxArchiveRecords = 5_000;
  let maxArchivePage = 5;
  let maxArchiveCharacters = 4_000_000;
  // Text.size counts code points. At four UTF-8 bytes each, this remains
  // comfortably below the 2 MiB Candid payload ceiling, including overhead.
  let maxPayloadCharacters = 350_000;

  // The recovery principal is fixed at installation. Invite secrets are never
  // retained in clear text; only their SHA-256 digest persists.
  let adminRecovery = recoveryAdmin;
  var admins : [Principal] = [];
  var viewers : [Principal] = [];
  var publishers : [Publisher] = [];
  var snapshots : [Snapshot] = [];
  var archives : [CardArchive] = [];
  var presentations : [Presentation] = [];
  var plainSummaries : [PlainSummary] = [];
  var projectInfo : [ProjectInfo] = [];
  var priorities : [PriorityList] = [];
  type TaskId = { cardId : Text; taskId : Text };
  type TaskRegistry = { bySource : Map.Map<Text, Nat>; ordered : List.List<TaskId> };
  let taskRegistries = Map.empty<Text, TaskRegistry>();
  let scopeCodes = Map.empty<Text, Text>();
  let reservedCodes = Map.empty<Text, Bool>();
  let taskSequences = Map.empty<Text, Nat>();
  type TaskMove = { taskId : Text; fromProject : Text; fromSource : Text; toProject : Text; toSource : Text; at : Int; by : Principal };
  let taskMoves = List.empty<TaskMove>();
  var taskIdsMigrated = false;
  var inviteDigest : Blob = Sha256.fromBlob(#sha256, inviteSecret.encodeUtf8());
  var inviteAvailable : Bool = true;

  if (inviteSecret.size() < 32 or inviteSecret.size() > 512) {
    Runtime.trap("initial invite secret must contain 32 to 512 characters");
  };
  if (adminRecovery.isAnonymous()) {
    Runtime.trap("recovery admin must be authenticated");
  };

  func fail(message : Text) : None { Runtime.trap(message) };

  func requireAuthenticated(caller : Principal) {
    if (caller.isAnonymous()) fail("anonymous caller not allowed");
  };

  func hasPrincipal(principals : [Principal], target : Principal) : Bool {
    for (principal in principals.vals()) {
      if (principal == target) return true;
    };
    false
  };

  func isAdmin(caller : Principal) : Bool {
    caller == adminRecovery or hasPrincipal(admins, caller)
  };

  func isPublisher(caller : Principal, projectId : Text) : Bool {
    for (grant in publishers.vals()) {
      if (grant.principal == caller and grant.projectId == projectId) return true;
    };
    false
  };

  func hasReadAccess(caller : Principal) : Bool {
    if (caller.isAnonymous()) return false;
    isAdmin(caller) or hasPrincipal(viewers, caller) or isAnyPublisher(caller) or isAnyProductManager(caller)
  };

  func canReadProject(caller : Principal, projectId : Text) : Bool {
    isAdmin(caller) or hasPrincipal(viewers, caller) or isPublisher(caller, projectId) or managesProject(caller, projectId)
  };

  func isAnyPublisher(caller : Principal) : Bool {
    for (grant in publishers.vals()) {
      if (grant.principal == caller) return true;
    };
    false
  };

  func requireAdmin(caller : Principal) {
    requireAuthenticated(caller);
    if (not isAdmin(caller)) fail("admin access required");
  };

  func hasColumn(columns : [Text], state : Text) : Bool {
    for (column in columns.vals()) {
      if (column == state) return true;
    };
    false
  };

  func validProjectId(projectId : Text) : Bool {
    if (projectId.size() == 0 or projectId.size() > 128) return false;
    for (character in projectId.toIter()) {
      let code = character.toNat32();
      let alphaNumeric = (code >= 48 and code <= 57) or
        (code >= 65 and code <= 90) or (code >= 97 and code <= 122);
      if (not alphaNumeric and character != '-' and character != '_' and character != '.') return false;
    };
    true
  };

  func validLink(link : Link) : Bool {
    if (link.title.size() == 0 or link.title.size() > 256) return false;
    if (link.url.size() < 10 or link.url.size() > 2048) return false;
    if (not link.url.startsWith(#text "https://")) return false;
    if (link.url.contains(#text "@") or link.url.contains(#text " ")) return false;
    if (link.url.startsWith(#text "https:///")) return false;
    true
  };

  func validate(input : SnapshotInput) {
    if (not validProjectId(input.projectId)) fail("invalid project id");
    if (input.title.size() == 0 or input.title.size() > 256) fail("invalid project title");
    if (input.lead.size() > 256) fail("lead is too long");
    if (input.columns.size() == 0 or input.columns.size() > maxColumns) fail("invalid column count");
    if (input.cards.size() > maxCardsPerProject) fail("too many cards");
    if (not validRevision(input.sourceRevision)) fail("source revision must be a SHA-256 hex digest");
    if (input.sourceUpdatedAt < 0) fail("invalid source timestamp");

    var payloadCharacters = input.projectId.size() + input.title.size() + input.lead.size() + input.sourceRevision.size();
    var columnPosition = 0;
    for (column in input.columns.vals()) {
      if (column.size() == 0 or column.size() > 64) fail("invalid column name");
      var priorPosition = 0;
      for (priorColumn in input.columns.vals()) {
        if (priorPosition < columnPosition and priorColumn == column) fail("duplicate column name");
        priorPosition += 1;
      };
      payloadCharacters += column.size();
      columnPosition += 1;
    };
    for (cardIndex in input.cards.keys()) {
      let card = input.cards[cardIndex];
      if (card.id.size() == 0 or card.id.size() > 128) fail("invalid card id");
      if (card.title.size() == 0 or card.title.size() > 512) fail("invalid card title");
      if (card.description.size() > 20_000) fail("card description is too long");
      if (card.owner.size() > 256) fail("card owner is too long");
      if (card.state.size() == 0 or card.state.size() > 64 or not hasColumn(input.columns, card.state)) {
        fail("card state is not a configured column");
      };
      if (card.evidence.size() > maxLinksPerCard) fail("too many evidence links");
      for (priorIndex in input.cards.keys()) {
        if (priorIndex < cardIndex and input.cards[priorIndex].id == card.id) fail("duplicate card id");
      };
      payloadCharacters += card.id.size() + card.title.size() + card.description.size() + card.state.size() + card.owner.size();
      for (link in card.evidence.vals()) {
        if (not validLink(link)) fail("invalid evidence link");
        payloadCharacters += link.title.size() + link.url.size();
      };
    };
    if (payloadCharacters > maxPayloadCharacters) fail("snapshot payload is too large");
  };

  func validRepository(repository : Text) : Bool {
    if (repository.size() == 0 or repository.size() > 160) return false;
    var segmentLength = 0;
    var segmentDots = 0;
    for (character in repository.toIter()) {
      let code = character.toNat32();
      if (code == 47) {
        if (segmentLength == 0 or (segmentLength <= 2 and segmentDots == segmentLength)) return false;
        segmentLength := 0;
        segmentDots := 0;
      } else {
        let digit = code >= 48 and code <= 57;
        let upper = code >= 65 and code <= 90;
        let lower = code >= 97 and code <= 122;
        let punctuation = code == 45 or code == 46 or code == 95;
        if (not digit and not upper and not lower and not punctuation) return false;
        segmentLength += 1;
        if (code == 46) segmentDots += 1;
      };
    };
    segmentLength > 0 and not (segmentLength <= 2 and segmentDots == segmentLength)
  };

  func validRevision(revision : Text) : Bool {
    if (revision.size() != 64) return false;
    for (character in revision.toIter()) {
      let code = character.toNat32();
      let digit = code >= 48 and code <= 57;
      let lowerHex = code >= 97 and code <= 102;
      let upperHex = code >= 65 and code <= 70;
      if (not digit and not lowerHex and not upperHex) return false;
    };
    true
  };

  func findSnapshot(projectId : Text) : ?Snapshot {
    for (snapshot in snapshots.vals()) {
      if (snapshot.data.projectId == projectId) return ?snapshot;
    };
    null
  };

  func snapshotIndex(projectId : Text) : ?Nat {
    var index = 0;
    for (snapshot in snapshots.vals()) {
      if (snapshot.data.projectId == projectId) return ?index;
      index += 1;
    };
    null
  };

  func equalData(left : SnapshotInput, right : SnapshotInput) : Bool {
    left == right
  };

  func visibleTo(caller : Principal, snapshot : Snapshot) : Bool {
    canReadProject(caller, snapshot.data.projectId)
  };

  func visiblePresentationTo(caller : Principal, presentation : Presentation) : Bool {
    canReadProject(caller, presentation.projectId)
  };
  func visiblePlainSummaryTo(caller : Principal, summary : PlainSummary) : Bool {
    canReadProject(caller, summary.projectId)
  };
  func visibleProjectInfoTo(caller : Principal, info : ProjectInfo) : Bool {
    canReadProject(caller, info.projectId)
  };

  func visiblePriorityTo(caller : Principal, priority : PriorityList) : Bool {
    canReadProject(caller, priority.projectId)
  };

  func completedState(state : Text) : Bool {
    let normalized = state.toLower();
    normalized == "done" or normalized == "complete" or normalized == "completed" or normalized == "closed"
  };

  func cardIn(input : SnapshotInput, cardId : Text) : ?Card {
    for (card in input.cards.vals()) if (card.id == cardId) return ?card;
    null
  };

  func archiveIndex(projectId : Text, cardId : Text, completedAt : Int) : ?Nat {
    var i = 0;
    for (entry in archives.vals()) {
      if (entry.projectId == projectId and entry.cardId == cardId and entry.completedAt == completedAt and entry.active) return ?i;
      i += 1;
    };
    null
  };

  func activeArchiveIndex(projectId : Text, cardId : Text) : ?Nat {
    var i = 0;
    for (entry in archives.vals()) {
      if (entry.projectId == projectId and entry.cardId == cardId and entry.active) return ?i;
      i += 1;
    };
    null
  };

  func archivePage(entries : [CardArchive], offset : Nat, limit : Nat) : [CardArchive] {
    if (limit == 0 or limit > maxArchivePage) fail("archive page limit must be between 1 and 5");
    if (offset >= entries.size()) return [];
    var page : [CardArchive] = [];
    var index = offset;
    var remaining = limit;
    while (index < entries.size() and remaining > 0) {
      page := page.concat([entries[index]]);
      index += 1;
      remaining -= 1;
    };
    page
  };

  func cardCharacters(card : Card) : Nat {
    var size = card.id.size() + card.title.size() + card.description.size() + card.state.size() + card.owner.size();
    for (link in card.evidence.vals()) size += link.title.size() + link.url.size();
    size
  };

  func archiveEntryCharacters(entry : CardArchive) : Nat {
    entry.projectId.size() + entry.cardId.size() + entry.sourceRevision.size() + cardCharacters(entry.card) + 160
  };

  func archiveCharacters() : Nat {
    var total = 0;
    for (entry in archives.vals()) total += archiveEntryCharacters(entry);
    total
  };

  func requireArchiveCapacity(additional : Nat, replacingIndex : ?Nat) {
    var total = archiveCharacters();
    switch (replacingIndex) {
      case (?index) { total -= archiveEntryCharacters(archives[index]) };
      case null {};
    };
    if (archives.size() >= maxArchiveRecords and replacingIndex == null) fail("archive history capacity reached");
    if (total + additional > maxArchiveCharacters) fail("archive storage capacity reached");
  };

  func resetReopened(projectId : Text, input : SnapshotInput) {
    archives := Array.tabulate<CardArchive>(archives.size(), func(i) {
      let old = archives[i];
      if (old.projectId == projectId and old.active) {
        switch (cardIn(input, old.cardId)) {
          case (?card) { if (not completedState(card.state)) { { old with active = false } } else old };
          case null old;
        }
      } else old
    });
  };

  func findPresentation(projectId : Text) : ?Presentation {
    for (presentation in presentations.vals()) {
      if (presentation.projectId == projectId) return ?presentation;
    };
    null
  };
  func findPriority(projectId : Text) : ?PriorityList {
    for (priority in priorities.vals()) if (priority.projectId == projectId) return ?priority;
    null
  };
  func priorityIndex(projectId : Text) : ?Nat {
    var index = 0;
    for (priority in priorities.vals()) { if (priority.projectId == projectId) return ?index; index += 1 };
    null
  };
  func nonBlank(value : Text) : Bool {
    for (character in value.toIter()) {
      let code = character.toNat32();
      let whitespace = (code >= 9 and code <= 13) or code == 32 or code == 160 or code == 5760 or
        (code >= 8192 and code <= 8202) or code == 8232 or code == 8233 or code == 8239 or
        code == 8287 or code == 12288 or code == 65279;
      if (not whitespace) return true;
    };
    false
  };
  func validatePriorities(input : PriorityInput, current : Snapshot) {
    if (input.sourceRevision != current.data.sourceRevision) fail("priority source revision is stale");
    if (input.items.size() > 30) fail("too many priority items");
    var total = input.sourceRevision.size();
    for (index in input.items.keys()) {
      let item = input.items[index];
      if (item.id.size() == 0 or item.id.size() > 80 or not nonBlank(item.id)) fail("invalid priority id");
      if (item.title.size() == 0 or item.title.size() > 160 or not nonBlank(item.title)) fail("invalid priority title");
      if (item.status != "ready" and item.status != "in_progress" and item.status != "blocked" and item.status != "paused" and item.status != "done") fail("invalid priority status");
      if (item.blockedReason.size() > 600 or item.nextAction.size() > 600) fail("priority action text is too long");
      if ((item.status == "blocked" or item.status == "paused") and not nonBlank(item.blockedReason)) fail("blocked or paused priority requires a blocked reason");
      if ((item.status == "ready" or item.status == "in_progress") and not nonBlank(item.nextAction)) fail("actionable priority requires a next action");
      if (item.cardIds.size() > 100) fail("too many priority card ids");
      for (prior in input.items.keys()) if (prior < index and input.items[prior].id == item.id) fail("duplicate priority id");
      for (cardIndex in item.cardIds.keys()) {
        let cardId = item.cardIds[cardIndex];
        if (cardId.size() == 0 or cardId.size() > 128) fail("invalid priority card id");
        if (not containsCard(current.data.cards, cardId)) fail("priority card id does not exist");
        for (previous in item.cardIds.keys()) if (previous < cardIndex and item.cardIds[previous] == cardId) fail("duplicate priority card id");
        total += cardId.size();
      };
      total += item.id.size() + item.title.size() + item.status.size() + item.blockedReason.size() + item.nextAction.size();
    };
    if (total > 30_000) fail("priority payload is too large");
  };

  func containsCard(cards : [Card], cardId : Text) : Bool {
    for (card in cards.vals()) {
      if (card.id == cardId) return true;
    };
    false
  };

  func validatePresentation(input : PresentationInput, current : Snapshot) {
    if (input.summary.size() > 600) fail("presentation summary is too long");
    if (input.glossary.size() > 200) fail("too many glossary definitions");
    if (input.sourceRevision != current.data.sourceRevision) fail("presentation source revision is stale");

    var totalCharacters = input.summary.size() + input.sourceRevision.size();
    for (index in input.glossary.keys()) {
      let item = input.glossary[index];
      if (item.term.size() == 0 or item.term.size() > 100) fail("invalid glossary term");
      if (item.definition.size() == 0 or item.definition.size() > 1200) fail("invalid glossary definition");
      switch (item.cardId) {
        case (?cardId) {
          if (cardId.size() == 0 or cardId.size() > 128) fail("invalid glossary card id");
          if (not containsCard(current.data.cards, cardId)) fail("glossary card id does not exist");
          totalCharacters += cardId.size();
        };
        case null {};
      };
      for (previousIndex in input.glossary.keys()) {
        if (previousIndex < index) {
          let previous = input.glossary[previousIndex];
          if (previous.term == item.term and previous.cardId == item.cardId) {
            fail("duplicate glossary term scope");
          };
        };
      };
      totalCharacters += item.term.size() + item.definition.size();
    };
    if (totalCharacters > 70_000) fail("presentation payload is too large");
  };

  func productIndex(id : Text) : ?Nat {
    for (i in products.keys()) if (products[i].id == id) return ?i;
    null
  };
  func isProductManager(caller : Principal, id : Text) : Bool {
    for (grant in productManagers.vals()) if (grant.principal == caller and grant.productId == id) return true;
    false
  };
  func isAnyProductManager(caller : Principal) : Bool {
    for (grant in productManagers.vals()) if (grant.principal == caller) return true;
    false
  };
  func managesProject(caller : Principal, projectId : Text) : Bool {
    for (product in products.vals()) if (isProductManager(caller, product.id) and hasColumn(product.data.projectIds, projectId)) return true;
    false
  };
  func requireProductManager(caller : Principal, id : Text) {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isProductManager(caller, id)) fail("product manager access required");
  };
  func storeProduct(index : Nat, value : Product) {
    products := Array.tabulate<Product>(products.size(), func(i) { if (i == index) value else products[i] });
  };
  public shared query ({ caller }) func canManageProduct(id : Text) : async Bool {
    not caller.isAnonymous() and (isAdmin(caller) or isProductManager(caller, id))
  };
  public shared query ({ caller }) func listProducts() : async [Product] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    var visible : [Product] = [];
    for (product in products.vals()) {
      if (isAdmin(caller) or hasPrincipal(viewers, caller) or isProductManager(caller, product.id)) {
        visible := visible.concat([product]);
      } else {
        let ids = product.data.projectIds.filter(func(id) { canReadProject(caller, id) });
        if (ids.size() > 0) visible := visible.concat([{ product with
          data = { product.data with projectIds = ids; summary = "" };
          items = product.items.filter(func(item) { hasColumn(ids, item.projectId) });
        }]);
      };
    };
    visible
  };
  public shared ({ caller }) func upsertProduct(id : Text, input : ProductInput, expectedRevision : Nat) : async Nat {
    requireAdmin(caller);
    if (not validProjectId(id)) fail("invalid product id");
    if (not nonBlank(input.title) or input.title.size() > 256) fail("invalid product title");
    if (input.cto.size() > 256 or input.summary.size() > 1200) fail("product overview is too long");
    if (input.projectIds.size() > maxProjects) fail("too many product projects");
    for (i in input.projectIds.keys()) {
      let projectId = input.projectIds[i];
      if (findSnapshot(projectId) == null) fail("product project does not exist");
      for (j in input.projectIds.keys()) if (j < i and input.projectIds[j] == projectId) fail("duplicate product project");
      for (other in products.vals()) if (other.id != id and hasColumn(other.data.projectIds, projectId)) fail("project already belongs to a product");
    };
    let index = productIndex(id);
    let old = switch (index) { case (?i) ?products[i]; case null null };
    let revision = switch (old) { case (?value) value.revision; case null 0 };
    if (revision != expectedRevision) fail("product revision conflict");
    let items = switch (old) { case (?value) value.items.filter(func(item) { hasColumn(input.projectIds, item.projectId) }); case null [] };
    let value : Product = { id; data = input; items; revision = revision + 1; updatedAt = Time.now(); updatedBy = caller };
    switch (index) {
      case (?i) storeProduct(i, value);
      case null { if (products.size() >= 30) fail("product limit reached"); products := products.concat([value]) };
    };
    value.revision
  };
  public shared ({ caller }) func publishProductPriorities(id : Text, items : [ProductPriorityItem], expectedRevision : Nat) : async Nat {
    requireProductManager(caller, id);
    let index = switch (productIndex(id)) { case (?i) i; case null fail("product does not exist") };
    let old = products[index];
    if (old.revision != expectedRevision) fail("product revision conflict");
    if (items.size() > maxProjects) fail("too many product priorities");
    for (i in items.keys()) {
      let item = items[i];
      if (not hasColumn(old.data.projectIds, item.projectId)) fail("priority project is not a product member");
      for (j in items.keys()) if (j < i and items[j].projectId == item.projectId) fail("duplicate priority project");
      if (item.status != "ready" and item.status != "in_progress" and item.status != "blocked" and item.status != "paused" and item.status != "done") fail("invalid priority status");
      if (item.blockedReason.size() > 600 or item.nextAction.size() > 600) fail("priority action text is too long");
      if ((item.status == "blocked" or item.status == "paused") and not nonBlank(item.blockedReason)) fail("blocked or paused priority requires a blocked reason");
      if ((item.status == "ready" or item.status == "in_progress") and not nonBlank(item.nextAction)) fail("actionable priority requires a next action");
    };
    let value = { old with items; revision = old.revision + 1; updatedAt = Time.now(); updatedBy = caller };
    storeProduct(index, value);
    value.revision
  };
  public shared ({ caller }) func publishProductOverview(id : Text, summary : Text, expectedRevision : Nat) : async Nat {
    requireProductManager(caller, id);
    let index = switch (productIndex(id)) { case (?i) i; case null fail("product does not exist") };
    let old = products[index];
    if (old.revision != expectedRevision) fail("product revision conflict");
    if (summary.size() > 1200) fail("product summary is too long");
    let value = { old with data = { old.data with summary }; revision = old.revision + 1; updatedAt = Time.now(); updatedBy = caller };
    storeProduct(index, value);
    value.revision
  };
  public shared ({ caller }) func setProductManager(id : Text, manager : Principal, enabled : Bool) : async () {
    requireAdmin(caller);
    if (productIndex(id) == null) fail("product does not exist");
    if (manager.isAnonymous()) fail("anonymous principal cannot be a product manager");
    if (enabled and not isProductManager(manager, id)) {
      if (productManagers.size() >= maxPublisherGrants) fail("product manager grant limit reached");
      productManagers := productManagers.concat([{ productId = id; principal = manager }]);
    } else if (not enabled) {
      productManagers := productManagers.filter(func(grant) { grant.productId != id or grant.principal != manager });
    };
  };

  public shared query ({ caller }) func session() : async Session {
    let admin = not caller.isAnonymous() and isAdmin(caller);
    {
      principal = caller;
      canRead = hasReadAccess(caller);
      isAdmin = admin;
    }
  };

  // ASCII mnemonics are short enough to dictate. Titles only seed codes;
  // stable scope keys reserve them permanently, including on name collisions.
  func words(name : Text) : [Text] {
    let parts = name.toUpper().split(#predicate(func(c) {
      let n = c.toNat32();
      not ((n >= 65 and n <= 90) or (n >= 48 and n <= 57))
    }));
    Array.fromIter<Text>(parts).filter(func(t) { t != "" })
  };

  func shorthand(parts : [Text], limit : Nat) : Text {
    if (parts.size() == 0) return "X";
    if (parts.size() == 1) {
      return Text.fromArray(Text.toArray(parts[0]).sliceToArray(0, limit));
    };
    if (parts[0] == "SEASON" and parts[1].toArray().all(Char.isDigit)) {
      return "S" # Text.fromArray(parts[1].toArray().sliceToArray(0, 4));
    };
    var result = "";
    for (word in parts.vals()) {
      if (result.size() < limit) result #= Text.fromChar(word.toArray()[0]);
    };
    result
  };

  func reserveCode(namespace : Text, key : Text, wanted : Text) : Text {
    let identity = namespace # "/" # key;
    switch (Map.get(scopeCodes, Text.compare, identity)) { case (?code) return code; case null {} };
    var code = wanted;
    var suffix = 1;
    while (Map.containsKey(reservedCodes, Text.compare, namespace # "/" # code)) {
      suffix += 1;
      code := wanted # Nat.toText(suffix);
    };
    Map.add(reservedCodes, Text.compare, namespace # "/" # code, true);
    Map.add(scopeCodes, Text.compare, identity, code);
    code
  };

  func boardPrefix(input : SnapshotInput) : Text {
    var productCode = "SOLO";
    var productWords : [Text] = [];
    for (product in products.vals()) {
      if (hasColumn(product.data.projectIds, input.projectId)) {
        productWords := words(product.data.title);
        let meaningful = productWords.filter(func(w) { w != "PROTOCOL" });
        let wanted = shorthand(meaningful, 4);
        productCode := reserveCode("product", product.id, if (wanted == "SOLO") "PROD" else wanted);
      };
    };
    let parts = words(input.title);
    let specific = parts.filter(func(w) { not hasColumn(productWords, w) });
    let boardCode = reserveCode("board:" # productCode, input.projectId, shorthand(if (specific.size() > 0) specific else parts, 3));
    productCode # "-" # boardCode
  };

  func registry(projectId : Text) : TaskRegistry {
    switch (Map.get(taskRegistries, Text.compare, projectId)) {
      case (?r) r;
      case null {
        let r : TaskRegistry = { bySource = Map.empty(); ordered = List.empty() };
        Map.add(taskRegistries, Text.compare, projectId, r);
        r
      };
    }
  };

  func issueId(r : TaskRegistry, cardId : Text, prefix : Text) {
    if (Map.containsKey(r.bySource, Text.compare, cardId)) return;
    let sequence = switch (Map.get(taskSequences, Text.compare, prefix)) { case (?last) last + 1; case null 1 };
    let taskId = prefix # "-" # Nat.toText(sequence);
    Map.add(taskSequences, Text.compare, prefix, sequence);
    Map.add(r.bySource, Text.compare, cardId, List.size(r.ordered));
    List.add(r.ordered, { cardId; taskId });
  };

  func assignTaskIds(input : SnapshotInput, sidecar : ?PriorityInput) {
    let r = registry(input.projectId);
    let prefix = boardPrefix(input);
    let associations = Map.empty<Text, Text>();
    switch (sidecar) {
      case (?data) {
        if (data.sourceRevision == input.sourceRevision) {
          for (item in data.items.vals()) {
            let wanted = shorthand(words(item.title), 4);
            let code = reserveCode("sub:" # prefix, item.id, if (wanted == "GEN") "GRP" else wanted);
            for (cardId in item.cardIds.vals()) {
              if (not Map.containsKey(associations, Text.compare, cardId)) {
                Map.add(associations, Text.compare, cardId, code);
              };
            };
          };
        };
      };
      case null {};
    };
    for (card in input.cards.vals()) {
      let sub = switch (Map.get(associations, Text.compare, card.id)) { case (?code) code; case null "GEN" };
      issueId(r, card.id, prefix # "-" # sub);
    };
  };

  system func postupgrade() {
    if (not taskIdsMigrated) {
      for (snapshot in snapshots.vals()) {
        let input = snapshot.data;
        assignTaskIds(input, switch (findPriority(input.projectId)) { case (?p) ?p.data; case null null });
        let r = registry(input.projectId);
        let fallback = boardPrefix(input) # "-GEN";
        for (entry in archives.vals()) {
          if (entry.projectId == input.projectId) issueId(r, entry.cardId, fallback);
        };
      };
      taskIdsMigrated := true;
    };
  };

  public shared query ({ caller }) func listTaskIds(projectId : Text, offset : Nat, limit : Nat) : async [TaskId] {
    requireAuthenticated(caller);
    if (not canReadProject(caller, projectId)) fail("board read access required");
    if (limit == 0 or limit > 500) fail("task ID page limit must be between 1 and 500");
    switch (Map.get(taskRegistries, Text.compare, projectId)) {
      case null [];
      case (?r) List.sliceToArray(r.ordered, offset, Nat.min(offset + limit, List.size(r.ordered)));
    }
  };

  // A source ID is local to a board. Only an explicit handoff may move a
  // task across those namespaces. The destination is bound before its next
  // publish, so an issued ID is never overwritten. No awaits inside the move.
  public shared ({ caller }) func transferTaskId(fromProject : Text, fromSource : Text, toProject : Text, toSource : Text, expectedTaskId : Text) : async () {
    requireAdmin(caller);
    if (fromProject == toProject and fromSource == toSource) fail("source and destination must differ");
    if (toSource.size() == 0 or toSource.size() > 128) fail("invalid destination card id");
    let source = switch (findSnapshot(fromProject)) { case (?s) s; case null fail("unknown source board") };
    if (findSnapshot(toProject) == null) fail("unknown destination board");
    if (containsCard(source.data.cards, fromSource)) fail("source card still on board");
    for (entry in archives.vals()) {
      if (entry.projectId == fromProject and entry.cardId == fromSource and entry.active and not entry.restored) {
        fail("source card has an active archive record");
      };
    };
    let origin = registry(fromProject);
    let destination = registry(toProject);
    let fromIndex = Map.get(origin.bySource, Text.compare, fromSource);
    switch (Map.get(destination.bySource, Text.compare, toSource)) {
      case (?i) {
        if (fromIndex == null and List.at(destination.ordered, i).taskId == expectedTaskId) return;
        fail("destination already has a task ID");
      };
      case null {};
    };
    let index = switch (fromIndex) { case (?i) i; case null fail("unknown source task ID") };
    if (List.at(origin.ordered, index).taskId != expectedTaskId) fail("source task ID changed");

    // Swap-remove in O(1); the permanent move record below captures lineage.
    let last = switch (List.removeLast(origin.ordered)) { case (?v) v; case null fail("task registry empty") };
    if (index < List.size(origin.ordered)) {
      List.put(origin.ordered, index, last);
      Map.add(origin.bySource, Text.compare, last.cardId, index);
    };
    Map.remove(origin.bySource, Text.compare, fromSource);
    Map.add(destination.bySource, Text.compare, toSource, List.size(destination.ordered));
    List.add(destination.ordered, { cardId = toSource; taskId = expectedTaskId });
    List.add(taskMoves, { taskId = expectedTaskId; fromProject; fromSource; toProject; toSource; at = Time.now(); by = caller });
  };

  public shared query ({ caller }) func listBoards() : async [Snapshot] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    snapshots.filter(func(snapshot) { visibleTo(caller, snapshot) })
  };

  public shared query ({ caller }) func canManageProject(projectId : Text) : async Bool {
    not caller.isAnonymous() and (isAdmin(caller) or isPublisher(caller, projectId))
  };

  public shared query ({ caller }) func listArchives(projectId : Text, offset : Nat, limit : Nat) : async [CardArchive] {
    requireAuthenticated(caller);
    if (not canReadProject(caller, projectId)) fail("board read access required");
    let now = Time.now();
    archivePage(archives.filter(func(entry) {
      entry.projectId == projectId and entry.active and not entry.restored and
      (entry.manual or now - entry.completedAt >= 72 * 60 * 60 * 1_000_000_000)
    }), offset, limit)
  };

  public shared query ({ caller }) func listArchiveHistory(projectId : Text, offset : Nat, limit : Nat) : async [CardArchive] {
    requireAuthenticated(caller);
    if (not canReadProject(caller, projectId)) fail("board read access required");
    archivePage(archives.filter(func(entry) { entry.projectId == projectId }), offset, limit)
  };

  public shared query ({ caller }) func listCompletionMetadata(projectId : Text, offset : Nat, limit : Nat) : async [CardArchive] {
    requireAuthenticated(caller);
    if (not canReadProject(caller, projectId)) fail("board read access required");
    archivePage(archives.filter(func(entry) { entry.projectId == projectId and entry.active and entry.completedAt > 0 }), offset, limit)
  };

  public shared ({ caller }) func publishCompletionMetadata(projectId : Text, sourceRevision : Text, entries : [CompletionEntry]) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    let snapshot = switch (findSnapshot(projectId)) { case (?value) value; case null fail("board snapshot does not exist") };
    if (snapshot.data.sourceRevision != sourceRevision) fail("stale source revision");
    if (entries.size() > maxCardsPerProject) fail("too many completion metadata entries");
    var entryIndex = 0;
    for (entry in entries.vals()) {
      var priorIndex = 0;
      for (prior in entries.vals()) {
        if (priorIndex < entryIndex and prior.cardId == entry.cardId) fail("duplicate completion card id");
        priorIndex += 1;
      };
      if (entry.completedAt < 0 or entry.completedAt > Time.now()) fail("invalid completion timestamp");
      let card = switch (cardIn(snapshot.data, entry.cardId)) { case (?value) value; case null fail("completion card id does not exist") };
      if (not completedState(card.state)) fail("completion metadata requires a completed card");
      switch (activeArchiveIndex(projectId, entry.cardId)) {
        case (?index) {
          let existing = archives[index];
          // Timestamp corrections within one uninterrupted completed cycle do
          // not reset a manual archive or a user's restore suppression.
          let updated : CardArchive = { existing with card; completedAt = entry.completedAt; sourceRevision };
          requireArchiveCapacity(archiveEntryCharacters(updated), ?index);
          archives := Array.tabulate<CardArchive>(archives.size(), func(i) { if (i == index) updated else archives[i] });
        };
        case null {
          // Reopen publication deactivates the prior cycle. A new entry is
          // therefore a new completion cycle with a fresh archive state.
          let created : CardArchive = { projectId; cardId = entry.cardId; card; completedAt = entry.completedAt; sourceRevision; archivedAt = 0; archivedBy = caller; manual = false; active = true; restored = false };
          requireArchiveCapacity(archiveEntryCharacters(created), null);
          archives := archives.concat([created]);
        };
      };
      entryIndex += 1;
    };
  };

  public shared ({ caller }) func archiveCard(projectId : Text, cardId : Text, sourceRevision : Text) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    let snapshot = switch (findSnapshot(projectId)) { case (?value) value; case null fail("board snapshot does not exist") };
    if (snapshot.data.sourceRevision != sourceRevision) fail("stale source revision");
    let card = switch (cardIn(snapshot.data, cardId)) { case (?value) value; case null fail("card id does not exist") };
    if (not completedState(card.state)) fail("only completed cards can be archived");
    switch (activeArchiveIndex(projectId, cardId)) {
      case (?index) {
        let old = archives[index];
        let updated : CardArchive = { old with card; sourceRevision; archivedAt = Time.now(); archivedBy = caller; manual = true; restored = false };
        requireArchiveCapacity(archiveEntryCharacters(updated), ?index);
        archives := Array.tabulate<CardArchive>(archives.size(), func(i) { if (i == index) updated else archives[i] });
      };
      case null {
        let created : CardArchive = { projectId; cardId; card; completedAt = 0; sourceRevision; archivedAt = Time.now(); archivedBy = caller; manual = true; active = true; restored = false };
        requireArchiveCapacity(archiveEntryCharacters(created), null);
        archives := archives.concat([created]);
      };
    };
  };

  public shared ({ caller }) func restoreCard(projectId : Text, cardId : Text, completedAt : Int, sourceRevision : Text) : async Card {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    let snapshot = switch (findSnapshot(projectId)) { case (?value) value; case null fail("board snapshot does not exist") };
    if (snapshot.data.sourceRevision != sourceRevision) fail("stale source revision");
    let currentCard = switch (cardIn(snapshot.data, cardId)) { case (?value) value; case null fail("card is no longer on the current board") };
    if (not completedState(currentCard.state)) fail("only completed cards can be restored from archive");
    switch (archiveIndex(projectId, cardId, completedAt)) {
      case (?index) {
        let old = archives[index];
        let updated : CardArchive = { old with manual = false; restored = true };
        archives := Array.tabulate<CardArchive>(archives.size(), func(i) { if (i == index) updated else archives[i] });
        currentCard
      };
      case null { fail("archive entry does not exist") };
    }
  };

  public shared query ({ caller }) func listPresentations() : async [Presentation] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    presentations.filter(func(presentation) { visiblePresentationTo(caller, presentation) })
  };
  public shared query ({ caller }) func listPlainSummaries() : async [PlainSummary] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    plainSummaries.filter(func(summary) { visiblePlainSummaryTo(caller, summary) })
  };
  public shared query ({ caller }) func listProjectInfo() : async [ProjectInfo] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    projectInfo.filter(func(info) { visibleProjectInfoTo(caller, info) })
  };
  public shared query ({ caller }) func listPriorities() : async [PriorityList] {
    requireAuthenticated(caller);
    if (not hasReadAccess(caller)) fail("board read access required");
    priorities.filter(func(priority) { visiblePriorityTo(caller, priority) })
  };
  public shared ({ caller }) func publishPriorities(projectId : Text, input : PriorityInput) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    savePriorities(caller, projectId, input);
  };

  func savePriorities(caller : Principal, projectId : Text, input : PriorityInput) {
    let current = switch (findSnapshot(projectId)) { case (?snapshot) snapshot; case null fail("board snapshot does not exist") };
    validatePriorities(input, current);
    switch (findPriority(projectId)) { case (?existing) { if (existing.data == input) return }; case null {} };
    let replacement : PriorityList = { projectId; data = input; publishedAt = Time.now(); publishedBy = caller };
    switch (priorityIndex(projectId)) {
      case (?index) { priorities := Array.tabulate<PriorityList>(priorities.size(), func(i) { if (i == index) replacement else priorities[i] }) };
      case null { priorities := priorities.concat([replacement]) };
    };
  };

  public shared ({ caller }) func publishPlainSummary(projectId : Text, input : PlainSummaryInput) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    let current = switch (findSnapshot(projectId)) {
      case (?snapshot) snapshot;
      case null fail("board snapshot does not exist");
    };
    if (input.summary.size() > 600) fail("plain summary is too long");
    if (input.sourceRevision != current.data.sourceRevision) fail("plain summary source revision is stale");

    switch (findPlainSummary(projectId)) {
      case (?existing) { if (existing.data == input) return };
      case null {};
    };

    let replacement : PlainSummary = {
      projectId;
      data = input;
      publishedAt = Time.now();
      publishedBy = caller;
    };
    switch (plainSummaryIndex(projectId)) {
      case (?index) {
        plainSummaries := Array.tabulate<PlainSummary>(plainSummaries.size(), func(i) {
          if (i == index) replacement else plainSummaries[i]
        });
      };
      case null {
        if (plainSummaries.size() >= maxProjects) fail("plain summary project limit reached");
        plainSummaries := plainSummaries.concat([replacement]);
      };
    };
  };

  public shared ({ caller }) func publishProjectInfo(projectId : Text, input : ProjectInfoInput) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    switch (findSnapshot(projectId)) {
      case (?_) {};
      case null fail("board snapshot does not exist");
    };
    if (not validRepository(input.repository)) fail("invalid repository slug");

    switch (findProjectInfo(projectId)) {
      case (?existing) { if (existing.data == input) return };
      case null {};
    };

    let replacement : ProjectInfo = {
      projectId;
      data = input;
      publishedAt = Time.now();
      publishedBy = caller;
    };
    switch (projectInfoIndex(projectId)) {
      case (?index) {
        projectInfo := Array.tabulate<ProjectInfo>(projectInfo.size(), func(i) {
          if (i == index) replacement else projectInfo[i]
        });
      };
      case null {
        if (projectInfo.size() >= maxProjects) fail("project info limit reached");
        projectInfo := projectInfo.concat([replacement]);
      };
    };
  };

  public shared ({ caller }) func publish(input : SnapshotInput, expectedRevision : Nat) : async Nat {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, input.projectId)) fail("publisher access required");
    let revision = saveBoard(caller, input, expectedRevision);
    assignTaskIds(input, switch (findPriority(input.projectId)) { case (?p) ?p.data; case null null });
    revision
  };

  public shared ({ caller }) func publishWithPriorities(input : SnapshotInput, expectedRevision : Nat, sidecar : PriorityInput) : async Nat {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, input.projectId)) fail("publisher access required");
    switch (findSnapshot(input.projectId)) {
      case (?current) {
        if (expectedRevision != current.revision) {
          let prior = findPriority(input.projectId);
          switch (prior) {
            case (?p) {
              if (equalData(current.data, input) and p.data == sidecar) return current.revision;
            };
            case null {};
          };
          fail("revision conflict");
        };
      };
      case null {};
    };
    let revision = saveBoard(caller, input, expectedRevision);
    savePriorities(caller, input.projectId, sidecar);
    assignTaskIds(input, ?sidecar);
    revision
  };

  func saveBoard(caller : Principal, input : SnapshotInput, expectedRevision : Nat) : Nat {
    validate(input);
    let current = findSnapshot(input.projectId);
    switch (current) {
      case (?snapshot) {
        if (equalData(snapshot.data, input)) return snapshot.revision;
        if (expectedRevision != snapshot.revision) fail("revision conflict");
        resetReopened(input.projectId, input);
        let replacement : Snapshot = {
          data = input;
          revision = snapshot.revision + 1;
          publishedAt = Time.now();
          publishedBy = caller;
        };
        switch (snapshotIndex(input.projectId)) {
          case (?index) { snapshots := Array.tabulate<Snapshot>(snapshots.size(), func(i) { if (i == index) replacement else snapshots[i] }) };
          case null { fail("snapshot index invariant failed") };
        };
        replacement.revision
      };
      case null {
        if (expectedRevision != 0) fail("revision conflict");
        if (snapshots.size() >= maxProjects) fail("project limit reached");
        let created : Snapshot = {
          data = input;
          revision = 1;
          publishedAt = Time.now();
          publishedBy = caller;
        };
        snapshots := snapshots.concat([created]);
        created.revision
      };
    }
  };

  public shared ({ caller }) func publishPresentation(projectId : Text, input : PresentationInput) : async () {
    requireAuthenticated(caller);
    if (not isAdmin(caller) and not isPublisher(caller, projectId)) fail("publisher access required");
    let current = switch (findSnapshot(projectId)) {
      case (?snapshot) snapshot;
      case null fail("board snapshot does not exist");
    };
    validatePresentation(input, current);

    switch (findPresentation(projectId)) {
      case (?existing) {
        if (existing.data == input) return;
      };
      case null {};
    };

    let replacement : Presentation = {
      projectId;
      data = input;
      publishedAt = Time.now();
      publishedBy = caller;
    };
    switch (presentationIndex(projectId)) {
      case (?index) {
        presentations := Array.tabulate<Presentation>(presentations.size(), func(i) {
          if (i == index) replacement else presentations[i]
        });
      };
      case null { presentations := presentations.concat([replacement]) };
    };
  };

  func findProjectInfo(projectId : Text) : ?ProjectInfo {
    for (info in projectInfo.vals()) {
      if (info.projectId == projectId) return ?info;
    };
    null
  };

  func projectInfoIndex(projectId : Text) : ?Nat {
    var index = 0;
    for (info in projectInfo.vals()) {
      if (info.projectId == projectId) return ?index;
      index += 1;
    };
    null
  };

  func findPlainSummary(projectId : Text) : ?PlainSummary {
    for (summary in plainSummaries.vals()) {
      if (summary.projectId == projectId) return ?summary;
    };
    null
  };

  func plainSummaryIndex(projectId : Text) : ?Nat {
    var index = 0;
    for (summary in plainSummaries.vals()) {
      if (summary.projectId == projectId) return ?index;
      index += 1;
    };
    null
  };

  func presentationIndex(projectId : Text) : ?Nat {
    var index = 0;
    for (presentation in presentations.vals()) {
      if (presentation.projectId == projectId) return ?index;
      index += 1;
    };
    null
  };

  public shared ({ caller }) func setPublisher(projectId : Text, publisher : Principal, enabled : Bool) : async () {
    requireAdmin(caller);
    if (not validProjectId(projectId)) fail("invalid project id");
    if (publisher.isAnonymous()) fail("anonymous principal cannot be a publisher");
    let exists = isPublisher(publisher, projectId);
    if (enabled and not exists) {
      if (publishers.size() >= maxPublisherGrants) fail("publisher grant limit reached");
      publishers := publishers.concat([{ projectId; principal = publisher }]);
    } else if (not enabled and exists) {
      publishers := publishers.filter(func(grant) { grant.projectId != projectId or grant.principal != publisher });
    };
  };

  // Only the fixed recovery identity can grant/revoke workspace administrators.
  public shared ({ caller }) func setAdmin(admin : Principal, enabled : Bool) : async () {
    requireAuthenticated(caller);
    if (caller != adminRecovery) fail("recovery admin required");
    if (admin.isAnonymous() or admin == adminRecovery) fail("invalid admin target");
    if (enabled and not hasPrincipal(admins, admin)) {
      if (admins.size() >= 100) fail("admin limit reached");
      admins := admins.concat([admin]);
    };
    if (not enabled) {
      admins := admins.filter(func(principal) { principal != admin });
      viewers := viewers.filter(func(principal) { principal != admin });
      publishers := publishers.filter(func(grant) { grant.principal != admin });
      productManagers := productManagers.filter(func(grant) { grant.principal != admin });
    };
  };

  public shared ({ caller }) func setViewer(viewer : Principal, enabled : Bool) : async () {
    requireAdmin(caller);
    if (viewer.isAnonymous()) fail("anonymous principal cannot be a viewer");
    let exists = hasPrincipal(viewers, viewer);
    if (enabled and not exists) {
      if (viewers.size() >= maxViewers) fail("viewer limit reached");
      viewers := viewers.concat([viewer]);
    };
    if (not enabled and exists) viewers := viewers.filter(func(principal) { principal != viewer });
  };

  public shared ({ caller }) func setInvite(secret : Text) : async () {
    requireAdmin(caller);
    if (secret.size() < 32 or secret.size() > 512) fail("invite secret must contain 32 to 512 characters");
    inviteDigest := Sha256.fromBlob(#sha256, secret.encodeUtf8());
    inviteAvailable := true;
  };

  public shared ({ caller }) func redeemInvite(secret : Text) : async () {
    requireAuthenticated(caller);
    if (not inviteAvailable) fail("invite is unavailable");
    if (secret.size() < 1 or secret.size() > 512) fail("invalid invite");
    let submittedDigest = Sha256.fromBlob(#sha256, secret.encodeUtf8());
    if (submittedDigest != inviteDigest) fail("invalid invite");
    // No await occurs before consuming the invite, so competing redemptions
    // cannot both observe it as available.
    inviteAvailable := false;
    if (not hasPrincipal(admins, caller)) {
      if (admins.size() >= 100) fail("admin limit reached");
      admins := admins.concat([caller]);
    };
  };

  public shared query ({ caller }) func cycleBalance() : async Nat {
    requireAdmin(caller);
    Cycles.balance()
  };

  var treasuryOperator : ?Principal = null;
  var additionalTreasuryOperators : [Principal] = [];
  var treasuryFrontend : ?Principal = null;
  var treasuryTargets : [Treasury.Target] = [];
  var treasuryHistory : [Treasury.Topup] = [];
  var treasuryConversion : ?Treasury.Conversion = null;
  var treasuryConversionState = "";
  transient var treasuryBusy = false;
  let oneDay = 86_400_000_000_000;
  let maxRefill = 10_000_000_000_000;

  func treasuryOwner() : Principal = Principal.fromActor(self);

  func canSpend(caller : Principal) : Bool {
    hasReadAccess(caller) and (
      caller == adminRecovery or treasuryOperator == ?caller or
      hasPrincipal(additionalTreasuryOperators, caller)
    )
  };

  func requireTreasuryOperator(caller : Principal) {
    if (not canSpend(caller)) fail("treasury operator required");
  };

  func findTarget(id : Principal) : Treasury.Target {
    for (target in treasuryTargets.vals()) {
      if (target.id == id) return target;
    };
    fail("unregistered canister");
  };

  func saveTarget(updated : Treasury.Target) {
    treasuryTargets := treasuryTargets.map(func(target) {
      if (target.id == updated.id) updated else target
    });
  };

  public shared ({ caller }) func configureTreasury(frontend : Principal, operator : Principal) : async () {
    if (caller != adminRecovery) fail("recovery owner required");
    if (frontend.isAnonymous() or frontend == treasuryOwner() or not hasReadAccess(operator)) fail("invalid canister or operator");
    switch (treasuryFrontend) {
      case (?old) { if (old != frontend) fail("frontend is already registered") };
      case null {
        treasuryFrontend := ?frontend;
        treasuryTargets := [frontend, treasuryOwner()].map(func(id) : Treasury.Target {
          { id; rule = null; observation = null; lastTopup = null }
        });
      };
    };
    treasuryOperator := ?operator;
  };

  public shared ({ caller }) func setTreasuryOperator(operator : Principal, enabled : Bool) : async () {
    if (caller != adminRecovery) fail("recovery owner required");
    if (operator.isAnonymous() or operator == adminRecovery) fail("invalid treasury operator");
    if (enabled) {
      if (not hasReadAccess(operator)) fail("board read access required");
      if (treasuryOperator != ?operator and not hasPrincipal(additionalTreasuryOperators, operator)) {
        if (additionalTreasuryOperators.size() >= maxViewers) fail("treasury operator limit reached");
        additionalTreasuryOperators := additionalTreasuryOperators.concat([operator]);
      };
    } else {
      if (treasuryOperator == ?operator) treasuryOperator := null;
      additionalTreasuryOperators := additionalTreasuryOperators.filter(func(existing) { existing != operator });
    };
  };

  public shared query ({ caller }) func treasuryOperatorStatus(operator : Principal) : async Bool {
    if (caller != adminRecovery) fail("recovery owner required");
    canSpend(operator)
  };

  public shared query ({ caller }) func treasuryOverview() : async Treasury.Overview {
    if (not hasReadAccess(caller)) fail("board read access required");
    let spending = canSpend(caller);
    {
      account = treasuryOwner();
      canSpend = spending;
      targets = treasuryTargets;
      conversion = if (spending) treasuryConversion else null;
      history = treasuryHistory;
      conversionStatus = if (spending) treasuryConversionState else "";
    }
  };

  public shared ({ caller }) func saveCycleRule(id : Principal, rule : Treasury.Rule) : async () {
    requireTreasuryOperator(caller);
    if (rule.amount == 0 or rule.amount > maxRefill or rule.threshold == 0 or rule.threshold > 100_000_000_000_000) {
      fail("enter a positive threshold up to 100 T and refill up to 10 T");
    };
    let target = findTarget(id);
    saveTarget({ target with rule = ?rule });
  };

  func sample(id : Principal) : async ?Treasury.Observation {
    try {
      let status = await Treasury.management.canister_status({ canister_id = id });
      let observation = { balance = status.cycles; dailyIdleBurn = status.idle_cycles_burned_per_day; at = Time.now() };
      saveTarget({ findTarget(id) with observation = ?observation });
      ?observation
    } catch (_) {
      saveTarget({ findTarget(id) with observation = null });
      null
    }
  };

  public shared ({ caller }) func refreshCycleBalances() : async () {
    if (not canSpend(caller)) fail("treasury operator required");
    if (treasuryBusy) fail("treasury is busy");
    for (target in treasuryTargets.vals()) { ignore await sample(target.id) };
  };

  func recordTopup(event : Treasury.Topup) {
    saveTarget({ findTarget(event.target) with lastTopup = ?event });
  };

  func refill(id : Principal, amount : Nat) : async () {
    let account = { owner = treasuryOwner(); subaccount = null };
    let fee = await Treasury.cycles.icrc1_fee();
    let balance = await Treasury.cycles.icrc1_balance_of(account);
    if (balance < amount + fee) return;

    let target = findTarget(id);
    let rule = switch (target.rule) { case (?r) r; case null return };
    if (not rule.enabled or rule.amount != amount) return;
    let observed = switch (target.observation) { case (?o) o; case null return };
    if (observed.balance > rule.threshold) return;
    switch (target.lastTopup) {
      case (?last) {
        if (last.block == null or Time.now() - last.at < oneDay) return;
      };
      case null {};
    };
    let now = Time.now();
    let pending = { target = id; amount; at = now; block = null; state = "Awaiting ledger confirmation" };
    recordTopup(pending);
    try {
      switch (await Treasury.cycles.withdraw({
        amount; to = id; from_subaccount = null; created_at_time = ?Nat64.fromNat(Int.abs(now));
      })) {
        case (#Ok(block)) {
          let done = { pending with block = ?block; state = "Completed" };
          recordTopup(done);
          treasuryHistory := [done].concat(treasuryHistory).sliceToArray(0, Nat.min(50, treasuryHistory.size() + 1));
        };
        case (#Err(#InsufficientFunds(_))) {
          recordTopup({ pending with state = "Reserve too low at withdrawal; no automatic retry" });
        };
        case (#Err(_)) {
          recordTopup({ pending with state = "Ledger returned an error; reconcile before retrying" });
        };
      }
    } catch (_) {
      recordTopup({ pending with state = "Outcome unknown; automatic top-ups paused for this canister" });
    }
  };

  func treasuryTick() : async () {
    if (treasuryBusy) return;
    treasuryBusy := true;
    try {
      for (target in treasuryTargets.vals()) {
        switch (await sample(target.id)) {
          case (?observed) {
            switch (findTarget(target.id).rule) {
              case (?rule) {
                if (rule.enabled and observed.balance <= rule.threshold) await refill(target.id, rule.amount);
              };
              case null {};
            }
          };
          case null {};
        }
      }
    } catch (_) {};
    treasuryBusy := false;
  };

  // Timers are installed on both initialization and upgrade. A pending write is
  // stable, so a lost callback cannot turn into a second automatic withdrawal.
  transient let _treasuryTimer = Timer.recurringTimer<system>(#seconds 900, treasuryTick);

  public shared ({ caller }) func treasuryBalances() : async Treasury.Balances {
    if (not hasReadAccess(caller)) fail("board read access required");
    let account = { owner = treasuryOwner(); subaccount = null };
    let icp = try { ?(await Treasury.icp.icrc1_balance_of(account)) } catch (_) { null };
    let tcycles = try { ?(await Treasury.cycles.icrc1_balance_of(account)) } catch (_) { null };
    let icpFee = try { ?(await Treasury.icp.icrc1_fee()) } catch (_) { null };
    let withdrawalFee = try { ?(await Treasury.cycles.icrc1_fee()) } catch (_) { null };
    { icp; tcycles; icpFee; withdrawalFee }
  };

  func resumeConversion(firstAttempt : Bool) : async () {
    let op = switch (treasuryConversion) { case (?value) value; case null return };
    if (op.minted != null) return;
    let payment : Nat64 = switch (op.payment) {
      case (?block) block;
      case null {
        let bytes = Blob.toArray(Principal.toBlob(treasuryOwner()));
        let subaccount = Blob.fromArray(Array.tabulate<Nat8>(32, func(i) {
          if (i == 0) Nat8.fromNat(bytes.size())
          else if (i <= bytes.size()) bytes[i - 1]
          else 0
        }));
        let result = await Treasury.icp.icrc1_transfer({
          to = { owner = Principal.fromActor(Treasury.cmc); subaccount = ?subaccount };
          from_subaccount = null;
          amount = op.amount;
          fee = null;
          memo = ?"\4d\49\4e\54\00\00\00\00";
          created_at_time = ?op.timestamp;
        });
        let block = switch (result) {
          case (#Ok(index)) index;
          case (#Err(#Duplicate({ duplicate_of }))) duplicate_of;
          case (#Err(#InsufficientFunds(_))) {
            if (firstAttempt) treasuryConversion := null;
            treasuryConversionState := if (firstAttempt) "Not enough ICP to cover the amount and ledger fee." else "Payment remains unconfirmed. Check treasury ledger history before proceeding.";
            return;
          };
          case (#Err(_)) {
            treasuryConversionState := "Payment unconfirmed. Resume uses the same timestamp and amount.";
            return;
          };
        };
        let index = Nat64.fromNat(block);
        treasuryConversion := ?{ op with payment = ?index };
        index
      };
    };
    switch (await Treasury.cmc.notify_mint_cycles({ block_index = payment; to_subaccount = null; deposit_memo = null })) {
      case (#Ok(result)) {
        treasuryConversion := ?{ op with payment = ?payment; minted = ?result.minted };
        treasuryConversionState := "Cycles credited to the treasury.";
      };
      case (#Err(#Refunded(_))) {
        treasuryConversion := null;
        treasuryConversionState := "The minting canister reported a refund. Check the treasury ICP balance.";
      };
      case (#Err(_)) {
        treasuryConversionState := "Mint unconfirmed. Resume checks the same ICP payment.";
      };
    }
  };

  public shared ({ caller }) func convertTreasuryIcp(amount : ?Nat) : async () {
    requireTreasuryOperator(caller);
    if (treasuryBusy) fail("treasury is busy");
    switch (amount) {
      case (?value) {
        switch (treasuryConversion) {
          case (?op) { if (op.minted == null) fail("resume the pending conversion first") };
          case null {};
        };
        if (value == 0 or value > 100_000_000_000) fail("enter a positive amount up to 1,000 ICP");
        treasuryConversion := ?{ amount = value; timestamp = Nat64.fromNat(Int.abs(Time.now())); payment = null; minted = null };
      };
      case null {
        switch (treasuryConversion) {
          case (?op) { if (op.minted != null) return };
          case null return;
        };
      };
    };
    treasuryBusy := true;
    treasuryConversionState := "Conversion in progress";
    try { await resumeConversion(amount != null) } catch (_) {
      treasuryConversionState := "Conversion outcome unconfirmed. Resume checks the same operation.";
    };
    treasuryBusy := false;
  };
}
