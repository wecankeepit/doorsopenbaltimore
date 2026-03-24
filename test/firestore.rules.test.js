const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const fs = require('fs');
const path = require('path');

// Load the Firestore rules
const rules = fs.readFileSync(path.join(__dirname, '..', 'firestore.rules'), 'utf8');

describe('Firestore Security Rules', () => {
  let testEnv;

  beforeAll(async () => {
    // Initialize the test environment with the rules
    testEnv = await initializeTestEnvironment({
      projectId: 'doors-open-baltimore-test',
      firestore: {
        rules: rules,
        host: 'localhost',
        port: 8081,
      },
    });
  });

  afterAll(async () => {
    // Clean up the test environment
    await testEnv.cleanup();
  });

  beforeEach(async () => {
    // Clear all data between tests
    await testEnv.clearFirestore();
  });

  // Helper function to create authenticated context
  function getAuthenticatedContext(uid = 'test-user') {
    return testEnv.authenticatedContext(uid);
  }

  // Helper function to create unauthenticated context
  function getUnauthenticatedContext() {
    return testEnv.unauthenticatedContext();
  }

  describe('SRS Security Test Cases', () => {
    describe('SEC-01: Unauthenticated user cannot read from users collection', () => {
      test('should fail when unauthenticated user attempts to read from users collection', async () => {
        const context = getUnauthenticatedContext();
        const docRef = context.firestore().collection('users').doc('any-user');

        await assertFails(docRef.get());
      });
    });

    describe('SEC-02: Unauthenticated user cannot read from sites collection', () => {
      test('should fail when unauthenticated user attempts to read from sites collection', async () => {
        const context = getUnauthenticatedContext();
        const docRef = context.firestore().collection('sites').doc('any-site');

        await assertFails(docRef.get());
      });
    });

    describe('SEC-03: Authenticated user (alice) can read her own document at /users/alice', () => {
      test('should succeed when alice reads her own document', async () => {
        const context = getAuthenticatedContext('alice');
        const docRef = context.firestore().collection('users').doc('alice');

        await assertSucceeds(docRef.get());
      });
    });

    describe('SEC-04: Authenticated user (alice) fails to write to another user\'s document at /users/bob', () => {
      test('should fail when alice attempts to write to bob\'s document', async () => {
        const context = getAuthenticatedContext('alice');
        const docRef = context.firestore().collection('users').doc('bob');

        await assertFails(docRef.set({
          email: 'bob@example.com',
          displayName: 'Bob'
        }));
      });
    });

    describe('SEC-05: Authenticated user fails to write to the sites collection', () => {
      test('should fail when authenticated user attempts to write to sites collection', async () => {
        const context = getAuthenticatedContext('alice');
        const docRef = context.firestore().collection('sites').doc('some-site');

        await assertFails(docRef.set({
          name: 'Test Site',
          description: 'A test site'
        }));
      });
    });

    describe('CHECK-IN-01: Volunteer can update explorer user document with check-in fields', () => {
      test('should succeed when volunteer updates totalCheckIns_2025 field', async () => {
        // First, create a volunteer user with proper roles
        const volunteerContext = getAuthenticatedContext('volunteer-uid');
        const volunteerDocRef = volunteerContext.firestore().collection('users').doc('volunteer-uid');
        
        await assertSucceeds(volunteerDocRef.set({
          email: 'volunteer@example.com',
          greetingName: 'Test Volunteer',
          roles: {
            volunteer_2025: true
          }
        }));

        // Create an explorer user
        const explorerContext = getAuthenticatedContext('explorer-uid');
        const explorerDocRef = explorerContext.firestore().collection('users').doc('explorer-uid');
        
        await assertSucceeds(explorerDocRef.set({
          email: 'explorer@example.com',
          greetingName: 'Test Explorer',
          totalCheckIns_2025: 0
        }));

        // Now test that the volunteer can update the explorer's check-in fields
        const volunteerContextForUpdate = getAuthenticatedContext('volunteer-uid');
        const explorerDocRefForUpdate = volunteerContextForUpdate.firestore().collection('users').doc('explorer-uid');
        
        await assertSucceeds(explorerDocRefForUpdate.update({
          lastCheckInSiteId: 'site-123',
          lastCheckInSiteName: 'Test Site',
          totalCheckIns_2025: 1,
          partySize: 2
        }));
      });

      test('should fail when volunteer tries to update non-allowed fields', async () => {
        // Create a volunteer user with proper roles
        const volunteerContext = getAuthenticatedContext('volunteer-uid-2');
        const volunteerDocRef = volunteerContext.firestore().collection('users').doc('volunteer-uid-2');
        
        await assertSucceeds(volunteerDocRef.set({
          email: 'volunteer2@example.com',
          greetingName: 'Test Volunteer 2',
          roles: {
            volunteer_2025: true
          }
        }));

        // Create an explorer user
        const explorerContext = getAuthenticatedContext('explorer-uid-2');
        const explorerDocRef = explorerContext.firestore().collection('users').doc('explorer-uid-2');
        
        await assertSucceeds(explorerDocRef.set({
          email: 'explorer2@example.com',
          greetingName: 'Test Explorer 2',
          totalCheckIns_2025: 0
        }));

        // Test that volunteer cannot update disallowed fields
        const volunteerContextForUpdate = getAuthenticatedContext('volunteer-uid-2');
        const explorerDocRefForUpdate = volunteerContextForUpdate.firestore().collection('users').doc('explorer-uid-2');
        
        await assertFails(explorerDocRefForUpdate.update({
          email: 'hacked@example.com', // This field should not be allowed
          totalCheckIns_2025: 1
        }));
      });
    });
  });
});
