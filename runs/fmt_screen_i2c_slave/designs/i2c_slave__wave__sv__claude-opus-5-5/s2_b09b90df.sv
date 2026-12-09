module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    localparam logic [6:0] DEV_ADDR = 7'h3C;

    // ---------------- synchronizers + glitch filters ----------------
    logic [1:0] scl_sync, sda_sync;
    logic       scl_f, sda_f, scl_prev, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync <= 2'b11;
            sda_sync <= 2'b11;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_cnt  <= '0;
            sda_cnt  <= '0;
        end else begin
            scl_sync <= {scl_sync[0], scl};
            sda_sync <= {sda_sync[0], sda_i};
            scl_prev <= scl_f;
            sda_prev <= sda_f;
            if (scl_sync[1] != scl_f) begin
                if (scl_cnt == 3'd7) begin
                    scl_f   <= scl_sync[1];
                    scl_cnt <= '0;
                end else
                    scl_cnt <= scl_cnt + 3'd1;
            end else
                scl_cnt <= '0;
            if (sda_sync[1] != sda_f) begin
                if (sda_cnt == 3'd7) begin
                    sda_f   <= sda_sync[1];
                    sda_cnt <= '0;
                end else
                    sda_cnt <= sda_cnt + 3'd1;
            end else
                sda_cnt <= '0;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = scl_f & scl_prev & sda_prev & ~sda_f;
        stop_c   = scl_f & scl_prev & ~sda_prev & sda_f;
    end

    // ---------------- protocol FSM ----------------
    typedef enum logic [2:0] {S_IDLE, S_RX, S_RX_ACK, S_TX, S_TX_ACK} state_t;
    state_t     state;
    logic [3:0] bcnt;
    logic [7:0] shreg;
    logic [7:0] txreg;
    logic [7:0] ptr;
    logic       is_addr, is_ptr, rw;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0: rd_data = reg0_o;
            8'd1: rd_data = reg1_o;
            8'd2: rd_data = reg2_o;
            8'd3: rd_data = reg3_o;
            8'd4: rd_data = reg4_i;
            8'd5: rd_data = reg5_i;
            8'd6: rd_data = reg6_i;
            8'd7: rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            bcnt    <= '0;
            shreg   <= '0;
            txreg   <= '0;
            ptr     <= '0;
            is_addr <= 1'b0;
            is_ptr  <= 1'b0;
            rw      <= 1'b0;
            reg0_o  <= '0;
            reg1_o  <= '0;
            reg2_o  <= '0;
            reg3_o  <= '0;
        end else if (start_c) begin
            state   <= S_RX;
            sda_o   <= 1'b1;
            bcnt    <= '0;
            is_addr <= 1'b1;
            is_ptr  <= 1'b0;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: sda_o <= 1'b1;

                S_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        bcnt  <= bcnt + 4'd1;
                    end else if (scl_fall && bcnt == 4'd8) begin
                        if (is_addr) begin
                            if (shreg[7:1] == DEV_ADDR) begin
                                rw    <= shreg[0];
                                sda_o <= 1'b0;
                                state <= S_RX_ACK;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            if (is_ptr) begin
                                ptr <= shreg;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            sda_o <= 1'b0;
                            state <= S_RX_ACK;
                        end
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        bcnt <= '0;
                        if (is_addr && rw) begin
                            txreg <= rd_data;
                            sda_o <= rd_data[7];
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                        is_ptr  <= is_addr;
                        is_addr <= 1'b0;
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        bcnt <= bcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= S_TX_ACK;
                        end else begin
                            sda_o <= txreg[6];
                            txreg <= {txreg[6:0], 1'b1};
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        if (sda_f) state <= S_IDLE;   // master NACK
                    end else if (scl_fall) begin
                        txreg <= rd_data;
                        sda_o <= rd_data[7];
                        bcnt  <= '0;
                        state <= S_TX;
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
