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

  typedef enum logic [3:0] {
    S_IDLE    = 4'd0,
    S_PRE     = 4'd1,
    S_RSTA    = 4'd2,
    S_HI_STA  = 4'd3,
    S_STA_SDA = 4'd4,
    S_STA_LO  = 4'd5,
    S_LO      = 4'd6,
    S_HI_SLOT = 4'd7,
    S_END     = 4'd8,
    S_STO_LO  = 4'd9,
    S_HI_STO  = 4'd10
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, shreg, rdat;
  logic        rxack, busy, al, tip, ifl;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [3:0]  slot;
  logic        bus_held;
  logic [16:0] tcnt;
  logic        prev_scl, prev_sda;
  logic        acc, cmd_go, seg_done, slotval, bus_start, bus_stop;
  logic        lost_bus, slot_is_data;

  // Bus access accepted on the first edge where cyc/stb are seen
  assign acc         = cyc_i & stb_i & ~ack_o;
  assign cmd_go      = acc & we_i & (adr_i == 3'd4) & en &
                       (dat_i[6] | dat_i[5] | dat_i[4]);
  // Segment is 2P cycles: tcnt runs 0 .. 2*prer+1
  assign seg_done    = (tcnt == {prer, 1'b1});
  assign bus_start   = scl_i & prev_scl & ~sda_i & prev_sda;
  assign bus_stop    = scl_i & prev_scl & sda_i & ~prev_sda;
  assign slot_is_data = (slot < 4'd8);
  assign slotval     = slot_is_data ? (c_wr ? shreg[7] : 1'b1)
                                    : (c_rd ? c_ack : 1'b1);
  assign lost_bus    = (state != S_IDLE) && bus_stop && !c_sto;

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rdat = prer[7:0];
      3'd1:    rdat = prer[15:8];
      3'd2:    rdat = {en, ien, 6'b000000};
      3'd3:    rdat = rxr;
      3'd4:    rdat = {rxack, busy, al, 3'b000, tip, ifl};
      default: rdat = 8'h00;
    endcase
  end

  // Bus outputs derived from the state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE:    begin scl_o = ~bus_held; sda_o = 1'b1;   end
      S_PRE:     begin scl_o = 1'b0;      sda_o = 1'b1;   end
      S_RSTA:    begin scl_o = 1'b0;      sda_o = 1'b1;   end
      S_HI_STA:  begin scl_o = 1'b1;      sda_o = 1'b1;   end
      S_STA_SDA: begin scl_o = 1'b1;      sda_o = 1'b0;   end
      S_STA_LO:  begin scl_o = 1'b0;      sda_o = 1'b0;   end
      S_LO:      begin scl_o = 1'b0;      sda_o = slotval; end
      S_HI_SLOT: begin scl_o = 1'b1;      sda_o = slotval; end
      S_END:     begin scl_o = 1'b0;      sda_o = slotval; end
      S_STO_LO:  begin scl_o = 1'b0;      sda_o = 1'b0;   end
      S_HI_STO:  begin scl_o = 1'b1;      sda_o = 1'b0;   end
      default:   begin scl_o = 1'b1;      sda_o = 1'b1;   end
    endcase
  end

  always_ff @(posedge clk) begin
    prev_scl <= scl_i;
    prev_sda <= sda_i;
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      slot     <= 4'd0;
      bus_held <= 1'b0;
      tcnt     <= 17'd0;
      state    <= S_IDLE;
      ack_o    <= 1'b0;
      inta_o   <= 1'b0;
      dat_o    <= 8'h00;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o  <= acc;
      inta_o <= ifl & ien;
      if (acc) dat_o <= rdat;

      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // Register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) ifl <= 1'b0;
          default: ;
        endcase
      end

      // Command start, arbitration loss, or sequencer step
      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        shreg <= txr;
        slot  <= 4'd0;
        tcnt  <= 17'd0;
        tip   <= 1'b1;
        if (dat_i[7]) begin
          al    <= 1'b0;
          state <= bus_held ? S_RSTA : S_HI_STA;
        end else if (!bus_held) begin
          state <= S_PRE;
        end else if (dat_i[5] | dat_i[4]) begin
          state <= S_LO;
        end else begin
          state <= S_STO_LO;
        end
      end else if (lost_bus) begin
        state    <= S_IDLE;
        bus_held <= 1'b0;
        al       <= 1'b1;
        tip      <= 1'b0;
        ifl      <= 1'b1;
        tcnt     <= 17'd0;
      end else begin
        case (state)
          S_IDLE: tcnt <= 17'd0;

          S_PRE: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= (c_wr | c_rd) ? S_LO : S_STO_LO;
            end else tcnt <= tcnt + 17'd1;
          end

          S_RSTA: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= S_HI_STA;
            end else tcnt <= tcnt + 17'd1;
          end

          S_STA_SDA: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= S_STA_LO;
            end else tcnt <= tcnt + 17'd1;
          end

          S_STA_LO: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= S_LO;
            end else tcnt <= tcnt + 17'd1;
          end

          S_LO: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= S_HI_SLOT;
            end else tcnt <= tcnt + 17'd1;
          end

          S_STO_LO: begin
            if (seg_done) begin
              tcnt  <= 17'd0;
              state <= S_HI_STO;
            end else tcnt <= tcnt + 17'd1;
          end

          S_END: begin
            if (seg_done) begin
              tcnt <= 17'd0;
              if (c_sto) begin
                state <= S_STO_LO;
              end else begin
                state    <= S_IDLE;
                bus_held <= 1'b1;
                tip      <= 1'b0;
                ifl      <= 1'b1;
              end
            end else tcnt <= tcnt + 17'd1;
          end

          // High phase of a START: count only while scl_i is high
          S_HI_STA: begin
            if (!scl_i) tcnt <= 17'd0;
            else if (!seg_done) tcnt <= tcnt + 17'd1;
            else begin
              tcnt  <= 17'd0;
              state <= S_STA_SDA;
            end
          end

          // High phase of a STOP: count only while scl_i is high
          S_HI_STO: begin
            if (!scl_i) tcnt <= 17'd0;
            else if (!seg_done) tcnt <= tcnt + 17'd1;
            else begin
              tcnt     <= 17'd0;
              state    <= S_IDLE;
              bus_held <= 1'b0;
              tip      <= 1'b0;
              ifl      <= 1'b1;
            end
          end

          // High phase of a data or acknowledge bit
          S_HI_SLOT: begin
            if (!scl_i) tcnt <= 17'd0;
            else if (!seg_done) tcnt <= tcnt + 17'd1;
            else begin
              tcnt <= 17'd0;
              if (slotval && !sda_i && (slot_is_data ? c_wr : c_rd)) begin
                // arbitration lost
                state    <= S_IDLE;
                bus_held <= 1'b0;
                al       <= 1'b1;
                tip      <= 1'b0;
                ifl      <= 1'b1;
              end else if (slot_is_data) begin
                shreg <= {shreg[6:0], 1'b0};
                if (c_rd) rxr <= {rxr[6:0], sda_i};
                slot  <= slot + 4'd1;
                state <= S_LO;
              end else begin
                if (c_wr) rxack <= sda_i;
                state <= S_END;
              end
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
