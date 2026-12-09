module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP} state_t;

  state_t      state;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic [15:0] prer;
  logic [15:0] pcnt;
  logic        ctr_en;
  logic        ctr_ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        iF, tip, al, busy, rxack;
  logic        holding, hold_sda;
  logic        sda_prev;

  logic        seq_active;
  logic        lvl_scl, lvl_sda;
  logic        wait_scl, tick;
  logic        bus_stop, bus_start;
  logic        arb_bit, lose_now;
  logic        access;
  logic [7:0]  rd_mux;

  assign seq_active = (state != S_IDLE);
  assign access     = cyc_i & stb_i & ~ack_o;
  assign bus_start  = scl_i & sda_prev & ~sda_i;
  assign bus_stop   = scl_i & ~sda_prev & sda_i;

  // Quarter-phase line levels
  always_comb begin
    lvl_scl = 1'b1;
    lvl_sda = 1'b1;
    case (state)
      S_IDLE: begin
        lvl_scl = ~holding;
        lvl_sda = holding ? hold_sda : 1'b1;
      end
      S_START: begin
        case (q)
          2'd0:    begin lvl_scl = 1'b0; lvl_sda = 1'b1; end
          2'd1:    begin lvl_scl = 1'b1; lvl_sda = 1'b1; end
          2'd2:    begin lvl_scl = 1'b1; lvl_sda = 1'b0; end
          default: begin lvl_scl = 1'b0; lvl_sda = 1'b0; end
        endcase
      end
      S_BIT: begin
        lvl_scl = (q == 2'd1) | (q == 2'd2);
        lvl_sda = c_wr ? txr[~bitcnt] : 1'b1;
      end
      S_ACK: begin
        lvl_scl = (q == 2'd1) | (q == 2'd2);
        lvl_sda = c_wr ? 1'b1 : c_ack;
      end
      S_STOP: begin
        case (q)
          2'd0:    begin lvl_scl = 1'b0; lvl_sda = 1'b0; end
          2'd1:    begin lvl_scl = 1'b1; lvl_sda = 1'b0; end
          default: begin lvl_scl = 1'b1; lvl_sda = 1'b1; end
        endcase
      end
      default: begin lvl_scl = 1'b1; lvl_sda = 1'b1; end
    endcase
  end

  assign scl_o = lvl_scl;
  assign sda_o = lvl_sda;

  // Clock-stretch aware quarter timing
  assign wait_scl = seq_active & lvl_scl & ~scl_i;
  assign tick     = seq_active & ~wait_scl & (pcnt == prer);

  // Arbitration conditions
  assign arb_bit = ((state == S_BIT) && (q == 2'd2) && c_wr && txr[~bitcnt] && ~sda_i) ||
                   ((state == S_ACK) && (q == 2'd2) && ~c_wr && c_ack && ~sda_i);
  assign lose_now = seq_active & ((bus_stop & (state != S_STOP)) | (tick & arb_bit));

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {ctr_en, ctr_ien, 6'd0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'd0, tip, iF};
      default: rd_mux = 8'd0;
    endcase
  end

  // Interrupt output
  always_comb begin
    inta_o = iF & ctr_ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= S_IDLE;
      q         <= 2'd0;
      bitcnt    <= 3'd0;
      prer      <= 16'hFFFF;
      pcnt      <= 16'd0;
      ctr_en    <= 1'b0;
      ctr_ien   <= 1'b0;
      txr       <= 8'd0;
      rxr       <= 8'd0;
      c_sta     <= 1'b0;
      c_sto     <= 1'b0;
      c_rd      <= 1'b0;
      c_wr      <= 1'b0;
      c_ack     <= 1'b0;
      iF        <= 1'b0;
      tip       <= 1'b0;
      al        <= 1'b0;
      busy      <= 1'b0;
      rxack     <= 1'b0;
      holding   <= 1'b0;
      hold_sda  <= 1'b1;
      sda_prev  <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'd0;
    end else begin
      sda_prev <= sda_i;

      // prescaler
      if (!seq_active || wait_scl || tick) pcnt <= 16'd0;
      else                                 pcnt <= pcnt + 16'd1;

      // bus acknowledge and read data
      ack_o <= access;
      if (access) dat_o <= rd_mux;

      // register writes
      if (access && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            ctr_en  <= dat_i[7];
            ctr_ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: begin
            if (dat_i[0]) iF <= 1'b0;
            if (ctr_en && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
              c_sta <= dat_i[7];
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              tip   <= 1'b1;
              if (dat_i[7]) al <= 1'b0;
              if (dat_i[7]) begin
                state <= S_START;
                q     <= holding ? 2'd0 : 2'd1;
              end else if (dat_i[5] | dat_i[4]) begin
                state  <= S_BIT;
                q      <= 2'd0;
                bitcnt <= 3'd0;
              end else begin
                state <= S_STOP;
                q     <= 2'd0;
              end
            end
          end
          default: ;
        endcase
      end

      // command sequencer
      if (tick && !lose_now) begin
        case (state)
          S_START: begin
            if (q == 2'd3) begin
              if (c_rd | c_wr) begin
                state  <= S_BIT;
                q      <= 2'd0;
                bitcnt <= 3'd0;
              end else if (c_sto) begin
                state <= S_STOP;
                q     <= 2'd0;
              end else begin
                state    <= S_IDLE;
                iF       <= 1'b1;
                tip      <= 1'b0;
                holding  <= 1'b1;
                hold_sda <= 1'b0;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_BIT: begin
            if (q == 2'd2) begin
              if (c_rd) rxr[~bitcnt] <= sda_i;
              q <= 2'd3;
            end else if (q == 2'd3) begin
              q <= 2'd0;
              if (bitcnt == 3'd7) state <= S_ACK;
              else                bitcnt <= bitcnt + 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end

          S_ACK: begin
            if (q == 2'd2) begin
              if (c_wr) rxack <= sda_i;
              q <= 2'd3;
            end else if (q == 2'd3) begin
              if (c_sto) begin
                state <= S_STOP;
                q     <= 2'd0;
              end else begin
                state    <= S_IDLE;
                iF       <= 1'b1;
                tip      <= 1'b0;
                holding  <= 1'b1;
                hold_sda <= c_wr ? 1'b1 : c_ack;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_STOP: begin
            if (q == 2'd2) begin
              state   <= S_IDLE;
              iF      <= 1'b1;
              tip     <= 1'b0;
              holding <= 1'b0;
            end else begin
              q <= q + 2'd1;
            end
          end

          default: ;
        endcase
      end

      // arbitration loss overrides everything
      if (lose_now) begin
        state   <= S_IDLE;
        al      <= 1'b1;
        iF      <= 1'b1;
        tip     <= 1'b0;
        holding <= 1'b0;
      end

      // bus busy tracking (START / STOP on the bus, whoever generated them)
      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;
    end
  end

endmodule
