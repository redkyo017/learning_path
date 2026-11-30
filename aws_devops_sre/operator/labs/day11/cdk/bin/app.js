const cdk = require('aws-cdk-lib');
const { OpslabStack } = require('../lib/stack');

const app = new cdk.App();
// No env: the stack is environment-agnostic, so synth needs no account, no Region, no credentials and makes no lookup.
new OpslabStack(app, 'OpslabDay11');
