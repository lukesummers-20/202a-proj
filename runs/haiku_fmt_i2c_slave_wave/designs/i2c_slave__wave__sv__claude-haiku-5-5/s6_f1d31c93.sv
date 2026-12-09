module i2c_sync_filter (
    input  logic clk,
    input  logic rst,
    input  logic raw,
    output logic stable
);
    logic       r1;
    logic       r2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            r1     <= 1'b1;
            r2     <= 1'b1;
            cnt    <= 3'd0;
            stable <= 1'b1;
        end else begin
            r1 <= raw;
            r2 <= r1;
            if (r2 != stable) begin
                if (cnt == 3'd4) begin
                    stable <= r2;
                    cnt    <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
        end
    end
endmodule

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
    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_RXACK,
        S_TX,
        S_TXACK
    } state_t;

    state_t      state;
    state_t      nxt;
    logic [3:0]  cnt;
    logic [7:0]  shreg;
    logic        addr_phase;
    logic        ptr_first;
    logic        nack;
    logic [7:0]  ptr;
    logic [7:0]  mux;
    logic [7:0]  rxbyte;

    logic s_scl;
    logic s_sda;
    logic scl_p;
    logic sda_p;

    logic rise_scl;
    logic fall_scl;
    logic start_ev;
    logic stop_ev;

    i2c_sync_filter u_f_scl (
        .clk(clk), .rst(rst), .raw(scl), .stable(s_scl)
    );
    i2c_sync_filter u_f_sda (
        .clk(clk), .rst(rst), .raw(sda_i), .stable(s_sda)
    );

    assign rise_scl = s_scl & ~scl_p;
    assign fall_scl = ~s_scl & scl_p;
    assign start_ev = sda_p & ~s_sda & s_scl;
    assign stop_ev  = ~sda_p & s_sda & s_scl;
    assign rxbyte   = {shreg[6:0], s_sda};

    // Read multiplexer for the pointer address
    always_comb begin
        case (ptr)
            8'd0:    mux = reg0_o;
            8'd1:    mux = reg1_o;
            8'd2:    mux = reg2_o;
            8'd3:    mux = reg3_o;
            8'd4:    mux = reg4_i;
            8'd5:    mux = reg5_i;
            8'd6:    mux = reg6_i;
            8'd7:    mux = reg7_i;
            default: mux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            nxt        <= S_IDLE;
            cnt        <= 4'd0;
            shreg      <= 8'd0;
            addr_phase <= 1'b0;
            ptr_first  <= 1'b0;
            nack       <= 1'b0;
            ptr        <= 8'd0;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
            sda_o      <= 1'b1;
            scl_p      <= 1'b1;
            sda_p      <= 1'b1;
        end else begin
            scl_p <= s_scl;
            sda_p <= s_sda;

            if (start_ev) begin
                state      <= S_RX;
                cnt        <= 4'd0;
                addr_phase <= 1'b1;
                ptr_first  <= 1'b0;
            end else if (stop_ev) begin
                state <= S_IDLE;
            end else if (rise_scl) begin
                case (state)
                    S_RX: begin
                        shreg <= rxbyte;
                        cnt   <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            state <= S_RXACK;
                            if (addr_phase) begin
                                addr_phase <= 1'b0;
                                if (rxbyte[7:1] == 7'h3C) begin
                                    nack <= 1'b0;
                                    if (rxbyte[0]) begin
                                        nxt <= S_TX;
                                    end else begin
                                        nxt       <= S_RX;
                                        ptr_first <= 1'b1;
                                    end
                                end else begin
                                    nack <= 1'b1;
                                    nxt  <= S_IDLE;
                                end
                            end else begin
                                nack <= 1'b0;
                                nxt  <= S_RX;
                                if (ptr_first) begin
                                    ptr       <= rxbyte;
                                    ptr_first <= 1'b0;
                                end else begin
                                    if (ptr <= 8'd3) begin
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            default: reg3_o <= rxbyte;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    S_RXACK: begin
                        cnt   <= 4'd0;
                        state <= nxt;
                    end

                    S_TX: begin
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            state <= S_TXACK;
                            ptr   <= ptr + 8'd1;
                        end
                    end

                    S_TXACK: begin
                        cnt <= 4'd0;
                        if (s_sda)
                            state <= S_IDLE;   // master NACK: stop sending
                        else
                            state <= S_TX;     // master ACK: send next byte
                    end

                    default: ;
                endcase
            end else if (fall_scl) begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (cnt == 4'd0)
                            sda_o <= 1'b1;
                    end

                    S_RXACK: begin
                        if (cnt == 4'd8)
                            sda_o <= nack;   // 0 = ACK, 1 = NACK (released)
                    end

                    S_TX: begin
                        if (cnt == 4'd0) begin
                            sda_o <= mux[7];
                            shreg <= {mux[6:0], 1'b0};
                        end else begin
                            sda_o <= shreg[7];
                            shreg <= {shreg[6:0], 1'b0};
                        end
                    end

                    S_TXACK: begin
                        sda_o <= 1'b1;
                    end

                    default: ;
                endcase
            end
        end
    end
endmodule
